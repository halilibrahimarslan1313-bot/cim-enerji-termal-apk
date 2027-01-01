import 'package:material_ui/material_ui.dart';

import '../models/ges_project.dart';
import '../services/cad_parser_service.dart';
import '../theme/app_theme.dart';

/// AutoCAD DXF / SVG / KML çizim dosyası yüklendiğinde katman seçimi,
/// masa/sıra yapısı ve ayrı masaları bölme ayarlarını gösteren onay penceresi.
class CadImportDialog extends StatefulWidget {
  final CadParsePreview preview;
  final int initialRowsPerTable;

  const CadImportDialog({
    super.key,
    required this.preview,
    required this.initialRowsPerTable,
  });

  @override
  State<CadImportDialog> createState() => _CadImportDialogState();
}

class _CadImportDialogState extends State<CadImportDialog> {
  late Set<String> _selectedLayers;
  late int _rowsPerTable;
  bool _splitSideBySide = true;
  bool _filterOutliers = true;

  @override
  void initState() {
    super.initState();
    _selectedLayers = Set<String>.from(widget.preview.defaultSelectedLayers);
    _rowsPerTable = widget.initialRowsPerTable.clamp(1, 4);
  }

  GesProject? _tryBuildPreviewProject() {
    if (_selectedLayers.isEmpty) return null;
    try {
      return widget.preview.buildProject(
        selectedLayers: _selectedLayers,
        rowsPerTable: _rowsPerTable,
        splitSideBySideTables: _splitSideBySide,
        filterOutlierSizes: _filterOutliers,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final previewProject = _tryBuildPreviewProject();
    final totalCandidates = widget.preview.allCandidates.length;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          const Icon(Icons.architecture_rounded, color: AppColors.primaryTeal),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${widget.preview.formatLabel} İçe Aktar',
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  widget.preview.fileName,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w400,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: previewProject != null
                      ? AppColors.panelOkFill
                      : AppColors.panelFaultFill,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: previewProject != null
                        ? AppColors.panelOk
                        : AppColors.panelFault,
                  ),
                ),
                child: previewProject != null
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Aktarılacak: ${previewProject.totalPanels} panel • '
                            '${previewProject.rows.length} sıra • '
                            '${previewProject.totalTables} masa',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryTealDark,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Çizimde toplam $totalCandidates dikdörtgen/blok adayı bulundu.',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      )
                    : const Text(
                        'Lütfen en az bir panel katmanı seçin.',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.panelFault,
                        ),
                      ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Panel Katmanlarını Seçin (Layer)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: widget.preview.layers.map((layer) {
                  final selected = _selectedLayers.contains(layer.name);
                  return FilterChip(
                    label: Text(
                      '${layer.name} (${layer.candidateCount})',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                      ),
                    ),
                    selected: selected,
                    selectedColor:
                        AppColors.primaryTeal.withValues(alpha: 0.18),
                    checkmarkColor: AppColors.primaryTeal,
                    onSelected: (val) {
                      setState(() {
                        if (val) {
                          _selectedLayers.add(layer.name);
                        } else {
                          _selectedLayers.remove(layer.name);
                        }
                      });
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              const Text(
                '1 masa kaç sıralı?',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [1, 2, 3, 4].map((count) {
                  final selected = _rowsPerTable == count;
                  return ChoiceChip(
                    label: Text('$count Sıralı'),
                    selected: selected,
                    selectedColor:
                        AppColors.primaryTeal.withValues(alpha: 0.2),
                    onSelected: (_) => setState(() => _rowsPerTable = count),
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text(
                  'Yürüyüş yolu boşluğundan ayrı masaları böl',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Aynı yatay hizadaki uzak masaları ayrı sıra olarak ayırır.',
                  style: TextStyle(fontSize: 11),
                ),
                value: _splitSideBySide,
                onChanged: (v) => setState(() => _splitSideBySide = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text(
                  'Sınır/yol gibi aykırı boyutları filtrele',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Medyan panel boyutundan çok büyük/küçük çerçeveleri yok sayar.',
                  style: TextStyle(fontSize: 11),
                ),
                value: _filterOutliers,
                onChanged: (v) => setState(() => _filterOutliers = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('İptal'),
        ),
        ElevatedButton.icon(
          onPressed: previewProject == null
              ? null
              : () => Navigator.pop(context, previewProject),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primaryTeal,
            foregroundColor: Colors.white,
          ),
          icon: const Icon(Icons.check_rounded, size: 18),
          label: const Text('Haritaya Aktar'),
        ),
      ],
    );
  }
}
