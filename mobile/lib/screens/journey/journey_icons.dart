import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Hikâye içeriğindeki ikon adını çizgi ikona çevirir (içerik emoji kullanmaz). Bilinmeyen ad yaprağa düşer.
IconData journeyIcon(String? name) => knownJourneyIcon(name) ?? LucideIcons.leaf;

/// Tanınan ikon adları; bilinmeyen ad null (içerik testleri bununla denetler).
IconData? knownJourneyIcon(String? name) => switch (name) {
      'hand' => LucideIcons.hand,
      'droplets' => LucideIcons.droplets,
      'shield' => LucideIcons.shieldCheck,
      'sun' => LucideIcons.sun,
      'layers' => LucideIcons.layers,
      'flask' => LucideIcons.flaskConical,
      'moon' => LucideIcons.moon,
      'calendar' => LucideIcons.calendarCheck,
      'info' => LucideIcons.info,
      'clock' => LucideIcons.clock,
      'ruler' => LucideIcons.ruler,
      'camera' => LucideIcons.camera,
      'flame' => LucideIcons.flame,
      'target' => LucideIcons.target,
      'citrus' => LucideIcons.citrus,
      'droplet' => LucideIcons.droplet,
      'sparkles' => LucideIcons.sparkles,
      'microscope' => LucideIcons.microscope,
      'smartphone' => LucideIcons.smartphone,
      'search' => LucideIcons.search,
      'palette' => LucideIcons.palette,
      'hourglass' => LucideIcons.hourglass,
      'feather' => LucideIcons.feather,
      'leaf' => LucideIcons.leaf,
      _ => null,
    };
