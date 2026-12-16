-- Pazaryeri iade talebi fotoğrafları: özel depo; istemciler doğrudan erişemez.
-- Yükleme ve imzalı görüntüleme bağlantısı yalnız backend'den (service_role) yapılır, bu yüzden
-- storage.objects üzerinde anon/authenticated için politika tanımlanmaz (RLS varsayılanı: erişim yok).

insert into storage.buckets (
  id,
  name,
  public,
  file_size_limit,
  allowed_mime_types
)
values (
  'return-photos',
  'return-photos',
  false,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;
