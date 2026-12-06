import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_ui.dart';
import '../../../../services/smart_cache/smart_cache_models.dart';
import '../../../../services/smart_cache/smart_cache_service.dart';
import '../providers/smart_cache_provider.dart';

/// Settings screen for **Inutix Smart Cache**.
///
/// Designed with Inutix's sober editorial surface hierarchy (inherits the
/// active theme palette & radii with zero hardcoded neon/AI gradients).
class SmartCacheSettingsPage extends ConsumerStatefulWidget {
  const SmartCacheSettingsPage({super.key});

  @override
  ConsumerState<SmartCacheSettingsPage> createState() =>
      _SmartCacheSettingsPageState();
}

class _SmartCacheSettingsPageState
    extends ConsumerState<SmartCacheSettingsPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(inutixSmartCacheProvider).refreshStatus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final service = ref.watch(inutixSmartCacheProvider);
    final config = service.config;
    final stats = service.stats;
    final device = service.deviceSnapshot;
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final muted = colors.onSurface.withValues(alpha: 0.66);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text(
            'Optimiza tu experiencia musical, prepara tus recursos favoritos y ahorra datos móviles.',
            style: text.bodyMedium?.copyWith(color: muted, height: 1.38),
          ),
        ),
        _StatsCard(
          stats: stats,
          device: device,
          isSyncing: service.isSyncing,
          enabled: config.enabled,
          onSyncNow: config.enabled && !service.isSyncing
              ? () async {
                  final added = await service.runPredictivePrefetch();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        added > 0
                            ? 'Precarga completada: $added recursos preparados.'
                            : 'Caché al día o pausada según tu red y batería.',
                      ),
                    ),
                  );
                }
              : null,
        ),
        const SizedBox(height: 16),
        _SectionLabel(title: 'ALMACENAMIENTO INTELIGENTE'),
        _EditorialGroupCard(
          children: [
            _SwitchRow(
              key: const ValueKey('smart-cache-master-toggle'),
              icon: Icons.bolt_rounded,
              title: 'Activar almacenamiento inteligente',
              subtitle:
                  'Aprende tus hábitos localmente y acelera portadas y Canvas.',
              value: config.enabled,
              onChanged: (v) =>
                  service.updateConfig(config.copyWith(enabled: v)),
            ),
            const _RowDivider(),
            _SwitchRow(
              key: const ValueKey('smart-cache-wifi-prefetch'),
              icon: Icons.wifi_rounded,
              title: 'Precargar recursos mediante Wi-Fi',
              subtitle:
                  'Respeta redes Wi-Fi medidas (hotspot) para evitar cargos.',
              value: config.wifiPrefetchEnabled,
              enabled: config.enabled,
              onChanged: (v) => service.updateConfig(
                config.copyWith(wifiPrefetchEnabled: v),
              ),
            ),
            const _RowDivider(),
            _SwitchRow(
              key: const ValueKey('smart-cache-auto-covers'),
              icon: Icons.image_outlined,
              title: 'Descargar portadas automáticamente',
              subtitle: 'Canciones recientes, artistas y playlists habituales.',
              value: config.autoDownloadCovers,
              enabled: config.enabled,
              onChanged: (v) => service.updateConfig(
                config.copyWith(autoDownloadCovers: v),
              ),
            ),
            const _RowDivider(),
            _SwitchRow(
              key: const ValueKey('smart-cache-auto-canvas'),
              icon: Icons.motion_photos_on_rounded,
              title: 'Descargar Canvas automáticamente',
              subtitle: 'Videos en bucle optimizados solo en red adecuada.',
              value: config.autoDownloadCanvas,
              enabled: config.enabled,
              onChanged: (v) => service.updateConfig(
                config.copyWith(autoDownloadCanvas: v),
              ),
            ),
            const _RowDivider(),
            _SwitchRow(
              key: const ValueKey('smart-cache-charging-only'),
              icon: Icons.battery_charging_full_rounded,
              title: 'Preferir descargas al estar cargando',
              subtitle: 'Pausa la precarga en segundo plano si usas batería.',
              value: config.preferWhileCharging,
              enabled: config.enabled,
              onChanged: (v) => service.updateConfig(
                config.copyWith(preferWhileCharging: v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SectionLabel(title: 'DATOS MÓVILES Y LÍMITES'),
        _EditorialGroupCard(
          children: [
            _ActionRow(
              key: const ValueKey('smart-cache-mobile-policy'),
              icon: Icons.signal_cellular_alt_rounded,
              title: 'Datos móviles',
              valueLabel: config.mobilePolicy.labelEs,
              subtitle: switch (config.mobilePolicy) {
                SmartCacheMobilePolicy.essentialOnly =>
                  'Usa caché local; no precarga videos ni sugerencias.',
                SmartCacheMobilePolicy.coversOnly =>
                  'Precarga portadas ligeras; bloquea Canvas.',
                SmartCacheMobilePolicy.allowAll =>
                  'Portadas y Canvas recientes dentro de tu tope diario.',
              },
              enabled: config.enabled,
              onTap: () => _pickMobilePolicy(context, service),
            ),
            const _RowDivider(),
            _ActionRow(
              key: const ValueKey('smart-cache-mobile-daily-cap'),
              icon: Icons.data_usage_rounded,
              title: 'Límite diario en datos móviles',
              valueLabel: config.mobileDailyLimitMb <= 0
                  ? 'Sin límite'
                  : '${config.mobileDailyLimitMb} MB / día',
              subtitle:
                  'Consumido hoy: ${formatSmartCacheBytes(stats.mobileBytesUsedToday)}',
              enabled: config.enabled,
              onTap: () => _pickMobileDailyCap(context, service),
            ),
            const _RowDivider(),
            _ActionRow(
              key: const ValueKey('smart-cache-storage-cap'),
              icon: Icons.sd_storage_outlined,
              title: 'Límite máximo de caché',
              valueLabel: config.autoScaleCap
                  ? 'Auto · ${formatSmartCacheBytes(stats.maxBytes)}'
                  : formatSmartCacheBytes(config.maxCacheBytes),
              subtitle: config.autoScaleCap
                  ? 'Se ajusta al espacio libre del dispositivo (hasta 5 GB).'
                  : 'Al llenarse, elimina automáticamente lo menos usado (LRU).',
              enabled: config.enabled,
              onTap: () => _pickStorageCap(context, service),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SectionLabel(title: 'ADMINISTRACIÓN'),
        _EditorialGroupCard(
          children: [
            _ActionRow(
              key: const ValueKey('smart-cache-view-resources'),
              icon: Icons.folder_copy_outlined,
              title: 'Consultar recursos almacenados',
              valueLabel: '${stats.coverCount + stats.canvasCount}',
              subtitle:
                  '${stats.coverCount} portadas · ${stats.canvasCount} Canvas',
              onTap: () => _showStoredResourcesSheet(context, service),
            ),
            const _RowDivider(),
            _ActionRow(
              key: const ValueKey('smart-cache-view-history'),
              icon: Icons.history_rounded,
              title: 'Historial de descargas automáticas',
              subtitle: 'Registro de precargas, limpiezas y errores.',
              onTap: () => _showHistorySheet(context, service),
            ),
            const _RowDivider(),
            _ActionRow(
              key: const ValueKey('smart-cache-clear'),
              icon: Icons.delete_sweep_outlined,
              title: 'Eliminar caché automática',
              subtitle:
                  'Libera espacio sin tocar jamás tus descargas offline permanentes.',
              destructive: true,
              onTap: () => _confirmClearCache(context, service),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Icon(Icons.shield_outlined, size: 15, color: muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Caché automática y descargas offline están aisladas: la limpieza nunca elimina canciones descargadas manualmente.',
                  style: text.bodySmall?.copyWith(color: muted, height: 1.35),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _pickMobilePolicy(
    BuildContext context,
    InutixSmartCacheService service,
  ) async {
    final selected = await showModalBottomSheet<SmartCacheMobilePolicy>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final current = service.config.mobilePolicy;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text(
                  'Comportamiento con datos móviles',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              for (final policy in SmartCacheMobilePolicy.values)
                ListTile(
                  title: Text(policy.labelEs),
                  subtitle: Text(switch (policy) {
                    SmartCacheMobilePolicy.essentialOnly =>
                      'Recomendado: no precarga videos ni recomendaciones en datos.',
                    SmartCacheMobilePolicy.coversOnly =>
                      'Solo portadas ligeras dentro del límite diario.',
                    SmartCacheMobilePolicy.allowAll =>
                      'Portadas y Canvas recientes dentro del límite diario.',
                  }),
                  trailing: policy == current
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.of(ctx).pop(policy),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (selected != null) {
      await service.updateConfig(
        service.config.copyWith(mobilePolicy: selected),
      );
    }
  }

  Future<void> _pickMobileDailyCap(
    BuildContext context,
    InutixSmartCacheService service,
  ) async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final current = service.config.mobileDailyLimitMb;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text(
                  'Límite diario en datos móviles',
                  style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              for (final mb in SmartCacheConfig.mobileDailyCapPresetsMb)
                ListTile(
                  title: Text(mb <= 0 ? 'Sin límite diario' : '$mb MB al día'),
                  trailing: mb == current
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () => Navigator.of(ctx).pop(mb),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (selected != null) {
      await service.updateConfig(
        service.config.copyWith(mobileDailyLimitMb: selected),
      );
    }
  }

  Future<void> _pickStorageCap(
    BuildContext context,
    InutixSmartCacheService service,
  ) async {
    final selected = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final current = service.config.maxCacheBytes;
        final isAuto = service.config.autoScaleCap;
        final autoBytes = service.config.effectiveMaxBytes(
          service.deviceSnapshot.deviceFreeBytes,
        );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Text(
                    'Límite máximo de almacenamiento',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.auto_awesome_rounded),
                  title: Text(
                    'Automático (${formatSmartCacheBytes(autoBytes)})',
                  ),
                  subtitle: const Text(
                    'Aumenta según el espacio disponible (hasta 5 GB)',
                  ),
                  trailing: isAuto ? const Icon(Icons.check_rounded) : null,
                  onTap: () => Navigator.of(ctx).pop(-2),
                ),
                const Divider(height: 1),
                for (final cap in SmartCacheConfig.presetCapBytes)
                  ListTile(
                    title: Text(formatSmartCacheBytes(cap)),
                    trailing: !isAuto && cap == current
                        ? const Icon(Icons.check_rounded)
                        : null,
                    onTap: () => Navigator.of(ctx).pop(cap),
                  ),
                ListTile(
                  leading: const Icon(Icons.tune_rounded),
                  title: const Text('Personalizado…'),
                  subtitle: const Text('Elegir entre 50 MB y 8 GB'),
                  onTap: () async {
                    Navigator.of(ctx).pop(-1);
                  },
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
    if (selected == null) return;
    if (selected == -2) {
      await service.updateConfig(
        service.config.copyWith(autoScaleCap: true),
      );
      return;
    }
    if (selected == -1 && context.mounted) {
      final custom = await _promptCustomCapMb(context, service);
      if (custom != null) {
        await service.updateConfig(
          service.config.copyWith(
            autoScaleCap: false,
            maxCacheBytes: (custom * SmartCacheConfig.mb).clamp(
              SmartCacheConfig.minCustomCacheBytes,
              SmartCacheConfig.maxCustomCacheBytes,
            ),
          ),
        );
      }
      return;
    }
    if (selected > 0) {
      await service.updateConfig(
        service.config.copyWith(autoScaleCap: false, maxCacheBytes: selected),
      );
    }
  }

  Future<int?> _promptCustomCapMb(
    BuildContext context,
    InutixSmartCacheService service,
  ) async {
    final controller = TextEditingController(
      text: '${service.config.maxCacheBytes ~/ SmartCacheConfig.mb}',
    );
    return showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Límite personalizado (MB)'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            hintText: 'Ej. 750',
            suffixText: 'MB',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final parsed = int.tryParse(controller.text.trim());
              if (parsed == null || parsed < 50 || parsed > 8192) return;
              Navigator.of(ctx).pop(parsed);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
  }

  Future<void> _showStoredResourcesSheet(
    BuildContext context,
    InutixSmartCacheService service,
  ) async {
    final entries = await service.listStoredResources();
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final colors = Theme.of(ctx).colorScheme;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.62,
          minChildSize: 0.35,
          maxChildSize: 0.9,
          builder: (_, scrollController) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Text(
                    'Recursos en caché (${entries.length})',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: entries.isEmpty
                      ? Center(
                          child: Text(
                            'Aún no hay recursos guardados en Smart Cache.',
                            style: TextStyle(
                              color: colors.onSurface.withValues(alpha: 0.64),
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollController,
                          itemCount: entries.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, index) {
                            final item = entries[index];
                            return ListTile(
                              leading: Icon(
                                item.kind.isVideo
                                    ? Icons.motion_photos_on_rounded
                                    : Icons.image_outlined,
                                size: 20,
                              ),
                              title: Text(
                                item.trackLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${item.kind.labelEs} · ${item.priority.labelEs} · ${item.hitCount} usos',
                              ),
                              trailing: Text(
                                formatSmartCacheBytes(item.bytes),
                                style: Theme.of(ctx).textTheme.labelMedium,
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _showHistorySheet(
    BuildContext context,
    InutixSmartCacheService service,
  ) async {
    final items = await service.listHistory();
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) {
        final colors = Theme.of(ctx).colorScheme;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.58,
          minChildSize: 0.35,
          maxChildSize: 0.88,
          builder: (_, scrollController) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Text(
                    'Historial de descargas automáticas',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: items.isEmpty
                      ? Center(
                          child: Text(
                            'Sin actividad registrada todavía.',
                            style: TextStyle(
                              color: colors.onSurface.withValues(alpha: 0.64),
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollController,
                          itemCount: items.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (_, index) {
                            final item = items[index];
                            final dt = DateTime.fromMillisecondsSinceEpoch(
                              item.createdMs,
                            );
                            final hh = dt.hour.toString().padLeft(2, '0');
                            final mm = dt.minute.toString().padLeft(2, '0');
                            return ListTile(
                              leading: Icon(
                                item.status == 'cached'
                                    ? Icons.check_circle_outline_rounded
                                    : (item.status == 'evicted'
                                        ? Icons.cleaning_services_outlined
                                        : Icons.info_outline_rounded),
                                size: 20,
                              ),
                              title: Text(
                                item.trackLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${item.kind.labelEs} · ${item.reason} · $hh:$mm',
                              ),
                              trailing: item.bytes > 0
                                  ? Text(formatSmartCacheBytes(item.bytes))
                                  : null,
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _confirmClearCache(
    BuildContext context,
    InutixSmartCacheService service,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Eliminar caché automática?'),
        content: const Text(
          'Se borrarán únicamente las portadas y Canvas guardados automáticamente por Smart Cache. Tus descargas offline permanentes permanecerán intactas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar caché'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await service.clearAutomaticCache();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Caché automática eliminada (descargas offline intactas).'),
        ),
      );
    }
  }
}

class _StatsCard extends StatelessWidget {
  const _StatsCard({
    required this.stats,
    required this.device,
    required this.isSyncing,
    required this.enabled,
    required this.onSyncNow,
  });

  final SmartCacheStats stats;
  final SmartCacheDeviceSnapshot device;
  final bool isSyncing;
  final bool enabled;
  final VoidCallback? onSyncNow;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final muted = colors.onSurface.withValues(alpha: 0.64);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark
        ? colors.surfaceContainerHigh
        : colors.surfaceContainerLow;
    final border = colors.onSurface.withValues(alpha: isDark ? 0.09 : 0.08);
    final radius = appCardRadiusFor(context);

    final lastSyncLabel = stats.lastSyncAt == null
        ? 'Pendiente'
        : '${stats.lastSyncAt!.day}/${stats.lastSyncAt!.month} '
            '${stats.lastSyncAt!.hour.toString().padLeft(2, '0')}:'
            '${stats.lastSyncAt!.minute.toString().padLeft(2, '0')}';

    final deviceBadge = [
      device.networkKind.labelEs,
      if (device.isCharging) 'Cargando' else '${device.batteryPct}%',
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatSmartCacheBytes(stats.usedBytes),
                      style: text.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'de ${formatSmartCacheBytes(stats.maxBytes)} asignados',
                      style: text.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
              FilledButton.tonalIcon(
                key: const ValueKey('smart-cache-sync-now'),
                onPressed: onSyncNow,
                icon: isSyncing
                    ? const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync_rounded, size: 17),
                label: Text(isSyncing ? 'Preparando…' : 'Precargar'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: stats.fillFraction,
              minHeight: 6,
              backgroundColor: colors.onSurface.withValues(alpha: 0.1),
              valueColor: AlwaysStoppedAnimation<Color>(colors.primary),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _MiniMetric(label: 'Portadas', value: '${stats.coverCount}'),
              _MiniMetric(label: 'Canvas', value: '${stats.canvasCount}'),
              _MiniMetric(label: 'Pendientes', value: '${stats.pendingCount}'),
            ],
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: border),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  stats.deviceFreeBytes > 0
                      ? 'Libre en equipo: ${formatSmartCacheBytes(stats.deviceFreeBytes)}'
                      : 'Estado: ${enabled ? 'Activo' : 'Desactivado'}',
                  style: text.bodySmall?.copyWith(color: muted),
                ),
              ),
              Text(
                'Última sinc.: $lastSyncLabel',
                style: text.bodySmall?.copyWith(color: muted),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            deviceBadge,
            style: text.labelSmall?.copyWith(
              color: colors.onSurface.withValues(alpha: 0.56),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          Text(label, style: text.labelSmall?.copyWith(color: muted)),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          letterSpacing: 0.9,
          fontWeight: FontWeight.w700,
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.52),
        ),
      ),
    );
  }
}

class _EditorialGroupCard extends StatelessWidget {
  const _EditorialGroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? colors.surfaceContainerHigh
            : colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(appCardRadiusFor(context)),
        border: Border.all(
          color: colors.onSurface.withValues(alpha: isDark ? 0.08 : 0.07),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(appCardRadiusFor(context)),
        child: Column(children: children),
      ),
    );
  }
}

class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      indent: 52,
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.07),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final opacity = enabled ? 1.0 : 0.45;
    return Opacity(
      opacity: opacity,
      child: SwitchListTile.adaptive(
        secondary: Icon(icon, size: 21, color: colors.onSurface.withValues(alpha: 0.82)),
        title: Text(
          title,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: colors.onSurface.withValues(alpha: 0.62),
          ),
        ),
        value: value,
        onChanged: enabled ? onChanged : null,
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.valueLabel,
    this.enabled = true,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? valueLabel;
  final bool enabled;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final fg = destructive ? colors.error : colors.onSurface;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(icon, size: 21, color: fg.withValues(alpha: 0.84)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: text.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: fg,
                            ),
                          ),
                        ),
                        if (valueLabel != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: colors.onSurface.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              valueLabel!,
                              style: text.labelSmall?.copyWith(
                                color: colors.onSurface.withValues(alpha: 0.86),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: text.bodySmall?.copyWith(
                        color: colors.onSurface.withValues(alpha: 0.62),
                        height: 1.32,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: colors.onSurface.withValues(alpha: 0.42),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
