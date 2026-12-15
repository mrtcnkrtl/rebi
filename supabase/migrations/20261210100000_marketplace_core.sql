-- =============================================================================
-- Rebi Hibrit Cilt Bakımı Pazaryeri & Hızlı Teslimat Çekirdek Şeması (Faz 1)
-- =============================================================================
-- Kapsam:
--   - 1P (Rebi / A3 Biyoteknoloji A.Ş.) + 3P (Yetkili Kozmetik Markaları,
--     Distribütörler ve Yerel Kozmetik Mağazaları)
--   - 6197 s. Kanun md. 24 uyumu: Eczane unvanlı satış yasağı (DB CHECK)
--   - 7524 s. Kanun / 9284 s. CB Kararı: %1 e-ticaret stopajı (tax_regime + matrah)
--   - 6493 s. Kanun: Lisanslı ödeme kuruluşu (iyzico/PayTR) alt üye işyeri & havuz
--   - Çift Lojistik: Hızlı Kurye (PostGIS mesafe/şube) + Ulusal Kargo (Geliver)
--   - Çift Taraflı Muhasebe Defteri (ledger_entries — append-only)
--   - Atomik Stok Rezervasyonu (SELECT ... FOR UPDATE RPC'leri)
--
-- Güvenlik ilkesi: Tüm yazma işlemleri yalnız backend (service_role) üzerinden
-- geçer; anon ve authenticated doğrudan yazamaz.
-- =============================================================================

create extension if not exists pgcrypto;
create extension if not exists postgis with schema extensions;

-- ── 1. Satıcılar (Merchants), KYC Evrakları ve Yetkili Kullanıcılar ──────────

create table if not exists public.merchants (
  id                    uuid primary key default gen_random_uuid(),
  slug                  text not null unique
                        check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$' and length(slug) <= 80),
  display_name          text not null
                        check (display_name !~* '(eczane|ecz\.|pharmacy|pharmacie)'),
  legal_name            text not null
                        check (legal_name !~* '(eczane|ecz\.|pharmacy|pharmacie)'),
  merchant_type         text not null default 'cosmetic_retailer'
                        check (merchant_type in ('first_party', 'brand_owner', 'authorized_distributor', 'cosmetic_retailer')),
  is_first_party        boolean not null default false,
  -- Vergi & ETK bilgileri
  tax_no                text not null,
  tax_office            text not null,
  mersis_no             text,
  kep_address           text,
  iban                  text not null,
  -- 9284 s. CB Kararı %1 e-ticaret stopajı yalnızca gerçek usul (real_usulu) 3P satıcılara uygulanır.
  tax_regime            text not null default 'real_usulu'
                        check (tax_regime in ('first_party', 'real_usulu', 'basit_usul', 'esnaf_muaf')),
  -- Ödeme kuruluşu (iyzico / PayTR) alt üye işyeri bağlantısı
  payment_provider      text not null default 'iyzico'
                        check (payment_provider in ('iyzico', 'paytr', 'mock')),
  sub_merchant_key      text,
  sub_merchant_type     text not null default 'LIMITED_OR_JOINT_STOCK_COMPANY'
                        check (sub_merchant_type in ('PRIVATE_COMPANY', 'LIMITED_OR_JOINT_STOCK_COMPANY')),
  sub_merchant_status   text not null default 'pending'
                        check (sub_merchant_status in ('pending', 'active', 'suspended')),
  -- KYC ve performans
  kyc_status            text not null default 'draft'
                        check (kyc_status in ('draft', 'pending_review', 'approved', 'rejected', 'suspended')),
  kyc_rejection_reason  text,
  commission_tier       text not null default 'standard'
                        check (commission_tier in ('first_party', 'launch', 'standard', 'enterprise')),
  rating_avg            numeric(3, 2) not null default 5.00 check (rating_avg >= 0 and rating_avg <= 5),
  rating_count          integer not null default 0 check (rating_count >= 0),
  cancel_rate           numeric(5, 4) not null default 0.0000 check (cancel_rate >= 0 and cancel_rate <= 1),
  sla_score             numeric(5, 2) not null default 100.00 check (sla_score >= 0 and sla_score <= 100),
  contact_email         text not null,
  contact_phone         text,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);

create index if not exists merchants_kyc_status_idx on public.merchants (kyc_status);
create index if not exists merchants_first_party_idx on public.merchants (is_first_party) where is_first_party = true;

create table if not exists public.merchant_documents (
  id              uuid primary key default gen_random_uuid(),
  merchant_id     uuid not null references public.merchants(id) on delete cascade,
  doc_type        text not null
                  check (doc_type in (
                    'tax_plate',
                    'signature_circular',
                    'trade_registry',
                    'brand_authorization',
                    'cosmetic_uts_firm',
                    'iban_proof'
                  )),
  storage_path    text not null,
  status          text not null default 'pending'
                  check (status in ('pending', 'approved', 'rejected', 'expired')),
  rejection_note  text,
  expires_at      date,
  reviewed_by     uuid,
  reviewed_at     timestamptz,
  created_at      timestamptz not null default now()
);

create index if not exists merchant_documents_merchant_idx on public.merchant_documents (merchant_id, doc_type);

create table if not exists public.merchant_members (
  id              uuid primary key default gen_random_uuid(),
  merchant_id     uuid not null references public.merchants(id) on delete cascade,
  user_id         uuid not null references auth.users(id) on delete cascade,
  role            text not null default 'operator'
                  check (role in ('owner', 'manager', 'operator', 'finance')),
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  unique (merchant_id, user_id)
);

create index if not exists merchant_members_user_idx on public.merchant_members (user_id) where is_active = true;

-- ── 2. Satıcı Şubeleri / Depoları (PostGIS Hızlı Kurye + Kargo Çıkış Noktası) ─

create table if not exists public.merchant_branches (
  id                       uuid primary key default gen_random_uuid(),
  merchant_id              uuid not null references public.merchants(id) on delete cascade,
  name                     text not null,
  city                     text not null,
  district                 text not null,
  neighborhood             text,
  address_text             text not null,
  lat                      numeric(9, 6) not null check (lat >= -90 and lat <= 90),
  lng                      numeric(9, 6) not null check (lng >= -180 and lng <= 180),
  location                 extensions.geography(Point, 4326),
  -- Hızlı Kurye ayarları
  courier_enabled          boolean not null default false,
  courier_mode             text not null default '3pl_only'
                           check (courier_mode in ('3pl_only', 'own_courier', 'hybrid')),
  delivery_radius_m        integer not null default 7000 check (delivery_radius_m >= 500 and delivery_radius_m <= 50000),
  prep_time_minutes        integer not null default 15 check (prep_time_minutes >= 5 and prep_time_minutes <= 180),
  min_courier_basket_minor integer not null default 25000 check (min_courier_basket_minor >= 0),
  working_hours            jsonb not null default '{}'::jsonb,
  is_accepting_orders      boolean not null default true,
  -- Ulusal Kargo ayarları
  cargo_enabled            boolean not null default true,
  cargo_sender_address_id  text,
  cargo_cutoff_hour        integer not null default 15 check (cargo_cutoff_hour >= 0 and cargo_cutoff_hour <= 23),
  max_ship_sla_hours       integer not null default 48 check (max_ship_sla_hours in (24, 48, 72)),
  is_active                boolean not null default true,
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now()
);

create or replace function public.marketplace_sync_branch_location()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.location := extensions.st_setsrid(extensions.st_makepoint(new.lng::double precision, new.lat::double precision), 4326)::extensions.geography;
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_merchant_branches_location on public.merchant_branches;
create trigger trg_merchant_branches_location
  before insert or update of lat, lng on public.merchant_branches
  for each row execute function public.marketplace_sync_branch_location();

create index if not exists merchant_branches_location_gix
  on public.merchant_branches using gist (location);
create index if not exists merchant_branches_merchant_idx
  on public.merchant_branches (merchant_id, is_active);

-- ── 3. Markalar, Canonical Katalog ve BuyBox Satıcı Teklifleri ───────────────

create table if not exists public.brands (
  id                   uuid primary key default gen_random_uuid(),
  slug                 text not null unique check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'),
  name                 text not null,
  uts_firm_no          text,
  is_verified          boolean not null default false,
  requires_auth_letter boolean not null default false,
  created_at           timestamptz not null default now()
);

create table if not exists public.catalog_products (
  id                     uuid primary key default gen_random_uuid(),
  store_product_id       uuid references public.store_products(id) on delete set null,
  brand_id               uuid references public.brands(id) on delete set null,
  slug                   text not null unique
                         check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$' and length(slug) <= 100),
  gtin_ean13             text unique,
  uts_notification_no    text,
  name_tr                text not null,
  name_en                text,
  summary_tr             text,
  summary_en             text,
  description_tr         text,
  description_en         text,
  usage_tr               text,
  usage_en               text,
  inci                   text,
  size_label             text,
  product_type           text not null default 'other'
                         check (product_type in ('cleanser', 'toner', 'serum', 'moisturizer', 'sunscreen', 'mask', 'other')),
  step_order             integer,
  ingredient_ids         jsonb not null default '[]'::jsonb,
  images                 jsonb not null default '[]'::jsonb,
  external_ref           jsonb not null default '{}'::jsonb,
  -- Kozmetik lojistik ve hijyen öznitelikleri
  desi                   numeric(6, 2) not null default 1.00 check (desi > 0),
  weight_grams           integer not null default 150 check (weight_grams > 0),
  temp_sensitive         boolean not null default false,
  fragile                boolean not null default true,
  hygiene_sealed         boolean not null default true,
  moderation_status      text not null default 'approved'
                         check (moderation_status in ('draft', 'pending_review', 'approved', 'rejected', 'archived')),
  moderation_note        text,
  created_by_merchant_id uuid references public.merchants(id) on delete set null,
  sort_order             integer not null default 100,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now()
);

create index if not exists catalog_products_mod_sort_idx
  on public.catalog_products (moderation_status, sort_order);
create index if not exists catalog_products_brand_idx
  on public.catalog_products (brand_id);

create table if not exists public.merchant_offers (
  id                  uuid primary key default gen_random_uuid(),
  catalog_product_id  uuid not null references public.catalog_products(id) on delete cascade,
  merchant_id         uuid not null references public.merchants(id) on delete cascade,
  branch_id           uuid not null references public.merchant_branches(id) on delete cascade,
  sku_code            text,
  price_minor         integer not null check (price_minor > 0),
  compare_at_minor    integer check (compare_at_minor is null or compare_at_minor >= price_minor),
  vat_rate            numeric(5, 2) not null default 20.00 check (vat_rate >= 0 and vat_rate <= 100),
  currency            text not null default 'TRY',
  stock_qty           integer not null default 0 check (stock_qty >= 0),
  reserved_qty        integer not null default 0 check (reserved_qty >= 0 and reserved_qty <= stock_qty),
  expiry_date         date,
  batch_lot_no        text,
  fulfillment_modes   text[] not null default array['cargo']::text[]
                      check (fulfillment_modes <@ array['courier', 'cargo']::text[] and cardinality(fulfillment_modes) > 0),
  status              text not null default 'active'
                      check (status in ('active', 'paused', 'out_of_stock', 'suspended')),
  buybox_score        numeric(6, 2) not null default 0,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  unique (catalog_product_id, branch_id)
);

create index if not exists merchant_offers_product_active_idx
  on public.merchant_offers (catalog_product_id, status, price_minor);
create index if not exists merchant_offers_merchant_idx
  on public.merchant_offers (merchant_id, status);

-- ── 4. Alıcı Adresleri ve Atomik Stok Rezervasyonu ───────────────────────────

create table if not exists public.buyer_addresses (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null references auth.users(id) on delete cascade,
  label              text not null default 'Ev',
  recipient_name     text not null,
  phone_masked       text,
  phone_encrypted    text not null,
  city               text not null,
  district           text not null,
  neighborhood       text,
  address_line       text not null,
  building_floor_apt text,
  delivery_note      text,
  lat                numeric(9, 6) check (lat is null or (lat >= -90 and lat <= 90)),
  lng                numeric(9, 6) check (lng is null or (lng >= -180 and lng <= 180)),
  location           extensions.geography(Point, 4326),
  invoice_type       text not null default 'individual' check (invoice_type in ('individual', 'corporate')),
  tax_info           jsonb not null default '{}'::jsonb,
  is_default         boolean not null default false,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

create index if not exists buyer_addresses_user_idx on public.buyer_addresses (user_id, is_default desc);

create table if not exists public.stock_reservations (
  id                  uuid primary key default gen_random_uuid(),
  offer_id            uuid not null references public.merchant_offers(id) on delete cascade,
  user_id             uuid not null,
  checkout_session_id text not null,
  quantity            integer not null check (quantity > 0),
  status              text not null default 'held'
                      check (status in ('held', 'consumed', 'released', 'expired')),
  expires_at          timestamptz not null,
  created_at          timestamptz not null default now(),
  unique (checkout_session_id, offer_id)
);

create index if not exists stock_reservations_expires_idx
  on public.stock_reservations (expires_at) where status = 'held';

-- Atomik stok rezervasyonu: aynı anda 2 alıcı son 1 ürünü alamaz.
create or replace function public.marketplace_reserve_stock(
  p_offer_id uuid,
  p_user_id uuid,
  p_checkout_session_id text,
  p_quantity integer,
  p_ttl_seconds integer default 600
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_available integer;
begin
  if p_quantity <= 0 then
    return false;
  end if;

  -- Süresi dolmuş rezervasyonları temizle (ilgili teklif için)
  with expired as (
    update public.stock_reservations
       set status = 'expired'
     where offer_id = p_offer_id
       and status = 'held'
       and expires_at < now()
    returning quantity
  )
  update public.merchant_offers o
     set reserved_qty = greatest(0, o.reserved_qty - coalesce((select sum(quantity) from expired), 0)),
         updated_at = now()
   where o.id = p_offer_id;

  -- Satırı kilitle ve müsait stoğu doğrula
  select (stock_qty - reserved_qty)
    into v_available
    from public.merchant_offers
   where id = p_offer_id
     and status = 'active'
   for update;

  if v_available is null or v_available < p_quantity then
    return false;
  end if;

  update public.merchant_offers
     set reserved_qty = reserved_qty + p_quantity,
         updated_at = now()
   where id = p_offer_id;

  insert into public.stock_reservations (offer_id, user_id, checkout_session_id, quantity, status, expires_at)
  values (p_offer_id, p_user_id, p_checkout_session_id, p_quantity, 'held', now() + make_interval(secs => greatest(60, p_ttl_seconds)))
  on conflict (checkout_session_id, offer_id) do update
    set quantity = excluded.quantity,
        status = 'held',
        expires_at = excluded.expires_at;

  return true;
end;
$$;

-- Ödeme başarıyla alındığında rezervasyonu kesin stok düşümüne çevirir.
create or replace function public.marketplace_consume_reservation(p_checkout_session_id text)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rec record;
  v_count integer := 0;
begin
  for v_rec in
    select id, offer_id, quantity
      from public.stock_reservations
     where checkout_session_id = p_checkout_session_id
       and status = 'held'
     for update
  loop
    update public.merchant_offers
       set stock_qty = greatest(0, stock_qty - v_rec.quantity),
           reserved_qty = greatest(0, reserved_qty - v_rec.quantity),
           status = case when greatest(0, stock_qty - v_rec.quantity) = 0 then 'out_of_stock' else status end,
           updated_at = now()
     where id = v_rec.offer_id;

    update public.stock_reservations
       set status = 'consumed'
     where id = v_rec.id;

    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- İptal veya süre dolumunda rezervasyonları serbest bırakır.
create or replace function public.marketplace_release_reservation(p_checkout_session_id text)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_rec record;
  v_count integer := 0;
begin
  for v_rec in
    select id, offer_id, quantity
      from public.stock_reservations
     where checkout_session_id = p_checkout_session_id
       and status = 'held'
     for update
  loop
    update public.merchant_offers
       set reserved_qty = greatest(0, reserved_qty - v_rec.quantity),
           updated_at = now()
     where id = v_rec.offer_id;

    update public.stock_reservations
       set status = 'released'
     where id = v_rec.id;

    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- İade/iptal sonrası stoğu geri ekler (satış dışı kalan teklif yeniden açılır).
create or replace function public.marketplace_restore_stock(p_offer_id uuid, p_quantity integer)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_quantity <= 0 then
    return;
  end if;
  update public.merchant_offers
     set stock_qty = stock_qty + p_quantity,
         status = case when status = 'out_of_stock' then 'active' else status end,
         updated_at = now()
   where id = p_offer_id;
end;
$$;

-- ── 5. Çoklu Satıcılı Siparişler (Orders -> Sub-Orders -> Items) ─────────────

create table if not exists public.orders (
  id                        uuid primary key default gen_random_uuid(),
  order_no                  text not null unique,
  user_id                   uuid not null,
  shipping_address_snapshot jsonb not null,
  billing_address_snapshot  jsonb not null default '{}'::jsonb,
  items_subtotal_minor      integer not null check (items_subtotal_minor >= 0),
  delivery_total_minor      integer not null default 0 check (delivery_total_minor >= 0),
  platform_fee_minor        integer not null default 0 check (platform_fee_minor >= 0),
  discount_total_minor      integer not null default 0 check (discount_total_minor >= 0),
  grand_total_minor         integer not null check (grand_total_minor > 0),
  currency                  text not null default 'TRY',
  payment_status            text not null default 'pending'
                            check (payment_status in ('pending', 'paid', 'partially_refunded', 'refunded', 'failed')),
  payment_provider          text not null default 'mock',
  provider_payment_id       text,
  idempotency_key           text not null unique,
  sales_contract_snapshot   jsonb not null default '{}'::jsonb,
  created_at                timestamptz not null default now(),
  updated_at                timestamptz not null default now()
);

create index if not exists orders_user_created_idx on public.orders (user_id, created_at desc);

create table if not exists public.sub_orders (
  id                          uuid primary key default gen_random_uuid(),
  sub_order_no                text not null unique,
  order_id                    uuid not null references public.orders(id) on delete cascade,
  merchant_id                 uuid not null references public.merchants(id),
  branch_id                   uuid not null references public.merchant_branches(id),
  fulfillment_type            text not null check (fulfillment_type in ('courier', 'cargo')),
  status                      text not null default 'pending_payment'
                              check (status in (
                                'pending_payment',
                                'paid',
                                'payment_failed',
                                'accepted',
                                'auto_cancelled',
                                'preparing',
                                'ready_for_pickup',
                                'in_transit',
                                'delivered',
                                'delivery_failed',
                                'dispute_opened',
                                'returned_refunded',
                                'completed'
                              )),
  accept_deadline_at          timestamptz,
  ship_deadline_at            timestamptz,
  escrow_release_at           timestamptz,
  items_subtotal_minor        integer not null check (items_subtotal_minor >= 0),
  delivery_fee_buyer_minor    integer not null default 0 check (delivery_fee_buyer_minor >= 0),
  delivery_fee_merchant_minor integer not null default 0 check (delivery_fee_merchant_minor >= 0),
  commission_total_minor      integer not null default 0 check (commission_total_minor >= 0),
  commission_vat_minor        integer not null default 0 check (commission_vat_minor >= 0),
  withholding_tax_minor       integer not null default 0 check (withholding_tax_minor >= 0),
  merchant_net_payout_minor   integer not null default 0,
  cancel_reason               text,
  accepted_at                 timestamptz,
  ready_at                    timestamptz,
  delivered_at                timestamptz,
  completed_at                timestamptz,
  created_at                  timestamptz not null default now(),
  updated_at                  timestamptz not null default now()
);

create index if not exists sub_orders_order_idx on public.sub_orders (order_id);
create index if not exists sub_orders_merchant_status_idx on public.sub_orders (merchant_id, status, created_at desc);

create table if not exists public.sub_order_items (
  id                              uuid primary key default gen_random_uuid(),
  sub_order_id                    uuid not null references public.sub_orders(id) on delete cascade,
  offer_id                        uuid not null references public.merchant_offers(id),
  catalog_product_id              uuid not null references public.catalog_products(id),
  product_snapshot                jsonb not null,
  quantity                        integer not null check (quantity > 0),
  unit_price_minor                integer not null check (unit_price_minor > 0),
  line_gross_minor                integer not null check (line_gross_minor > 0),
  vat_rate                        numeric(5, 2) not null default 20.00,
  line_net_excl_vat_minor         integer not null check (line_net_excl_vat_minor > 0),
  commission_rate_bps             integer not null default 0 check (commission_rate_bps >= 0 and commission_rate_bps <= 5000),
  commission_minor                integer not null default 0 check (commission_minor >= 0),
  withholding_tax_minor           integer not null default 0 check (withholding_tax_minor >= 0),
  sub_merchant_payout_minor       integer not null default 0,
  provider_payment_transaction_id text,
  escrow_status                   text not null default 'held'
                                  check (escrow_status in ('held', 'approved', 'disputed', 'refunded')),
  created_at                      timestamptz not null default now()
);

create index if not exists sub_order_items_sub_order_idx on public.sub_order_items (sub_order_id);

-- ── 6. Çift Lojistik: Ulusal Kargo (Geliver) & Hızlı Kurye (3PL / Kendi) ─────

create table if not exists public.cargo_shipments (
  id                   uuid primary key default gen_random_uuid(),
  sub_order_id         uuid not null unique references public.sub_orders(id) on delete cascade,
  provider             text not null default 'geliver',
  carrier_code         text not null,
  external_shipment_id text,
  campaign_barcode     text,
  tracking_number      text,
  label_pdf_url        text,
  desi                 numeric(6, 2) not null default 1.00,
  actual_cost_minor    integer not null default 0,
  status               text not null default 'label_created'
                       check (status in ('label_created', 'picked_up', 'in_transit', 'out_for_delivery', 'delivered', 'returned', 'cancelled')),
  events               jsonb not null default '[]'::jsonb,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now()
);

create table if not exists public.courier_deliveries (
  id                     uuid primary key default gen_random_uuid(),
  sub_order_id           uuid not null unique references public.sub_orders(id) on delete cascade,
  dispatch_mode          text not null check (dispatch_mode in ('3pl', 'own_courier')),
  provider               text not null check (provider in ('vigo', 'pakettaxi', 'banabikurye', 'own_courier', 'mock')),
  external_job_id        text,
  quoted_fee_minor       integer not null default 0,
  actual_fee_minor       integer not null default 0,
  courier_name           text,
  courier_masked_phone   text,
  last_lat               numeric(9, 6),
  last_lng               numeric(9, 6),
  last_location_at       timestamptz,
  eta_minutes            integer,
  delivery_pin_hash      text not null,
  proof_photo_url        text,
  own_courier_token_hash text,
  status                 text not null default 'searching'
                         check (status in ('searching', 'assigned', 'arrived_pickup', 'picked_up', 'arrived_dropoff', 'delivered', 'failed', 'cancelled')),
  events                 jsonb not null default '[]'::jsonb,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now()
);

-- ── 7. Dinamik Komisyon Kuralları & Çift Taraflı Muhasebe Defteri (Ledger) ───

create table if not exists public.commission_rules (
  id               uuid primary key default gen_random_uuid(),
  name             text not null,
  priority         integer not null default 100,
  merchant_id      uuid references public.merchants(id) on delete cascade,
  brand_id         uuid references public.brands(id) on delete cascade,
  product_type     text check (product_type is null or product_type in ('cleanser', 'toner', 'serum', 'moisturizer', 'sunscreen', 'mask', 'other')),
  fulfillment_type text check (fulfillment_type is null or fulfillment_type in ('courier', 'cargo')),
  rate_bps         integer not null check (rate_bps >= 0 and rate_bps <= 5000),
  fixed_fee_minor  integer not null default 0 check (fixed_fee_minor >= 0),
  effective_from   timestamptz not null default now(),
  effective_to     timestamptz,
  is_active        boolean not null default true,
  created_at       timestamptz not null default now()
);

create index if not exists commission_rules_active_prio_idx
  on public.commission_rules (is_active, priority);

-- Append-only çift taraflı yevmiye tablosu. UPDATE ve DELETE engellidir.
create table if not exists public.ledger_entries (
  id           uuid primary key default gen_random_uuid(),
  journal_id   uuid not null,
  sub_order_id uuid references public.sub_orders(id) on delete restrict,
  merchant_id  uuid references public.merchants(id) on delete restrict,
  account_code text not null
               check (account_code in (
                 'buyer_clearing',
                 'provider_fee_expense',
                 'platform_commission_rev',
                 'platform_vat_payable',
                 'withholding_tax_payable',
                 'logistics_clearing',
                 'merchant_escrow_payable',
                 'merchant_available_balance',
                 'merchant_payout_cash',
                 'first_party_revenue',
                 'first_party_vat_payable',
                 'refund_clearing'
               )),
  direction    text not null check (direction in ('debit', 'credit')),
  amount_minor integer not null check (amount_minor > 0),
  currency     text not null default 'TRY',
  description  text not null,
  created_at   timestamptz not null default now()
);

create index if not exists ledger_entries_journal_idx on public.ledger_entries (journal_id);
create index if not exists ledger_entries_merchant_idx on public.ledger_entries (merchant_id, created_at desc);
create index if not exists ledger_entries_sub_order_idx on public.ledger_entries (sub_order_id);

create or replace function public.marketplace_prevent_ledger_mutation()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  raise exception 'ledger_entries is append-only; write a reversing journal entry instead.';
end;
$$;

drop trigger if exists trg_ledger_entries_immutable on public.ledger_entries;
create trigger trg_ledger_entries_immutable
  before update or delete on public.ledger_entries
  for each row execute function public.marketplace_prevent_ledger_mutation();

-- ── 8. İade/Uyuşmazlık, Doğrulanmış Cilt Tipi Yorumları, Webhook & Audit ─────

create table if not exists public.return_disputes (
  id                  uuid primary key default gen_random_uuid(),
  sub_order_id        uuid not null references public.sub_orders(id) on delete cascade,
  sub_order_item_id   uuid references public.sub_order_items(id) on delete set null,
  buyer_id            uuid not null,
  reason              text not null
                      check (reason in (
                        'unopened_withdrawal',
                        'damaged_in_transit',
                        'wrong_item',
                        'expired_product',
                        'counterfeit_suspect',
                        'missing_item'
                      )),
  hygiene_seal_intact boolean not null default false,
  description         text,
  evidence_photos     jsonb not null default '[]'::jsonb,
  return_cargo_code   text,
  status              text not null default 'opened'
                      check (status in ('opened', 'merchant_review', 'return_shipping', 'admin_arbitration', 'approved_refund', 'rejected')),
  resolution_note     text,
  refunded_minor      integer not null default 0 check (refunded_minor >= 0),
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);

create index if not exists return_disputes_sub_order_idx on public.return_disputes (sub_order_id, status);

create table if not exists public.product_reviews (
  id                 uuid primary key default gen_random_uuid(),
  catalog_product_id uuid not null references public.catalog_products(id) on delete cascade,
  merchant_id        uuid not null references public.merchants(id) on delete cascade,
  sub_order_item_id  uuid not null unique references public.sub_order_items(id) on delete cascade,
  user_id            uuid not null,
  product_rating     integer not null check (product_rating between 1 and 5),
  seller_rating      integer not null check (seller_rating between 1 and 5),
  delivery_rating    integer not null check (delivery_rating between 1 and 5),
  buyer_skin_type    text,
  buyer_concerns     text[] not null default array[]::text[],
  comment            text,
  photos             jsonb not null default '[]'::jsonb,
  moderation_status  text not null default 'approved'
                     check (moderation_status in ('pending', 'approved', 'rejected')),
  created_at         timestamptz not null default now()
);

create index if not exists product_reviews_product_idx
  on public.product_reviews (catalog_product_id, moderation_status, created_at desc);

create table if not exists public.payment_webhook_events (
  id                uuid primary key default gen_random_uuid(),
  provider          text not null,
  provider_event_id text not null,
  event_type        text not null,
  payload           jsonb not null,
  processed_at      timestamptz not null default now(),
  unique (provider, provider_event_id)
);

create table if not exists public.marketplace_audit_logs (
  id          uuid primary key default gen_random_uuid(),
  actor_id    text not null,
  actor_role  text not null,
  action      text not null,
  entity_type text not null,
  entity_id   text not null,
  meta        jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);

create index if not exists marketplace_audit_entity_idx
  on public.marketplace_audit_logs (entity_type, entity_id, created_at desc);

-- ── 9. RLS: İstemciye Kapalı (Tüm Operasyonlar Backend service_role İle) ─────

do $$
declare
  t text;
begin
  foreach t in array array[
    'merchants',
    'merchant_documents',
    'merchant_members',
    'merchant_branches',
    'brands',
    'catalog_products',
    'merchant_offers',
    'buyer_addresses',
    'stock_reservations',
    'orders',
    'sub_orders',
    'sub_order_items',
    'cargo_shipments',
    'courier_deliveries',
    'commission_rules',
    'ledger_entries',
    'return_disputes',
    'product_reviews',
    'payment_webhook_events',
    'marketplace_audit_logs'
  ]
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('revoke all on public.%I from authenticated', t);
  end loop;
end $$;

-- Varsayılan küresel komisyon kuralı (3P satıcılar için %15 KDV dahil; 1P kodda %0)
insert into public.commission_rules (name, priority, rate_bps, fixed_fee_minor, is_active)
select 'Varsayılan 3P Kozmetik Komisyonu (%15)', 1000, 1500, 0, true
where not exists (
  select 1 from public.commission_rules where priority = 1000 and merchant_id is null and brand_id is null
);

-- -----------------------------------------------------------------------------
-- Stok fonksiyonları yalnız backend'e (service_role) açık.
-- SECURITY DEFINER fonksiyonlar Postgres'te varsayılan olarak PUBLIC'e EXECUTE verir; Supabase REST
-- (/rest/v1/rpc/...) üzerinden anon anahtarla çağrılıp stok kilitlenebilir ya da düşürülebilirdi.
-- -----------------------------------------------------------------------------
revoke execute on function public.marketplace_reserve_stock(uuid, uuid, text, integer, integer)
  from public, anon, authenticated;
revoke execute on function public.marketplace_consume_reservation(text) from public, anon, authenticated;
revoke execute on function public.marketplace_release_reservation(text) from public, anon, authenticated;
grant execute on function public.marketplace_reserve_stock(uuid, uuid, text, integer, integer) to service_role;
grant execute on function public.marketplace_consume_reservation(text) to service_role;
grant execute on function public.marketplace_release_reservation(text) to service_role;
revoke execute on function public.marketplace_restore_stock(uuid, integer) from public, anon, authenticated;
grant execute on function public.marketplace_restore_stock(uuid, integer) to service_role;

-- -----------------------------------------------------------------------------
-- Servisin tuttuğu ve ayrı sütunu olmayan alanlar (ör. checkout_url, branch_name) bu sütunda saklanır.
-- -----------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array[
    'merchants', 'merchant_branches', 'brands', 'catalog_products', 'merchant_offers', 'orders', 'sub_orders',
    'sub_order_items', 'cargo_shipments', 'courier_deliveries', 'return_disputes', 'product_reviews'
  ]
  loop
    execute format('alter table public.%I add column if not exists extra jsonb not null default ''{}''::jsonb', t);
  end loop;
end $$;
