import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../../domain/models/local_backup.dart';
import '../../domain/repositories/i_backup_repository.dart';
import '../../services/io_utils.dart';
import '../providers/app_state_provider.dart';
import '../providers/catalog_provider.dart';
import '../providers/sales_provider.dart';
import 'offline_setup_screen.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _isExporting = false;
  String? _lastExportPath;
  String? _lastExportHash;

  final _restorePathCtrl = TextEditingController();

  @override
  void dispose() {
    _restorePathCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleExport() async {
    setState(() => _isExporting = true);
    try {
      final backupRepo = context.read<IBackupRepository>();
      final docDir = await getApplicationDocumentsDirectory();
      final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final targetPath = '${docDir.path}/SmartBillStandalone/Backups/SmartBill_Backup_$timestamp.json';

      final path = await backupRepo.exportToFile(targetPath);
      final backup = await backupRepo.exportBackup();

      setState(() {
        _lastExportPath = path;
        _lastExportHash = backup.toMap()['checksum_sha256'] as String?;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Backup exported successfully to:\n$path'),
            backgroundColor: Colors.green,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export error: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _handleRestore() async {
    final path = _restorePathCtrl.text.trim();
    if (path.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please provide a backup file path.')),
      );
      return;
    }

    final exists = await backupFileExists(path);
    if (!mounted) return;
    if (!exists) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('File does not exist at specified path.')),
      );
      return;
    }

    try {
      final content = await readBackupFile(path);
      final Map<String, dynamic> data = jsonDecode(content);
      final backup = LocalBackup.fromMap(data);

      if (!mounted) return;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Confirm Database Restore', style: TextStyle(fontWeight: FontWeight.w900)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Integrity verified with SHA256 checksum. Restoring will replace current local database records with:'),
              const SizedBox(height: 12),
              Text('• Store: ${backup.businessProfile?.name ?? "Unknown"}', style: const TextStyle(fontWeight: FontWeight.bold)),
              Text('• Products: ${backup.products.length}'),
              Text('• Invoices: ${backup.invoices.length}'),
              Text('• Stock Records: ${backup.stockMovements.length}'),
              const SizedBox(height: 12),
              const Text('Are you sure you want to proceed?', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
              child: const Text('Restore Now'),
            ),
          ],
        ),
      );

      if (confirm == true && mounted) {
        final backupRepo = context.read<IBackupRepository>();
        final appState = context.read<AppStateProvider>();
        final catalog = context.read<CatalogProvider>();
        final sales = context.read<SalesProvider>();
        final messenger = ScaffoldMessenger.of(context);

        await backupRepo.restoreBackup(backup);

        // Refresh providers
        await appState.initialize();
        await catalog.loadCatalog();
        await sales.loadSales();

        messenger.showSnackBar(
          const SnackBar(content: Text('Database successfully restored!'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore verification failed: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppStateProvider>();
    final business = appState.businessProfile;

    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
        title: const Text('Database Backup & Disaster Recovery', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        backgroundColor: Color(0xFF0D0D10),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFFF8FAFC)),
          tooltip: 'Back to Settings',
          onPressed: () => Navigator.maybePop(context),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Local Backup, Restore & Store Settings',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Color(0xFFF8FAFC)),
            ),
            const Text(
              'Protect your business data with verified local exports. All backups are integrity-sealed.',
              style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF), fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 24),

            // Profile card
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: const BorderSide(color: Color(0xFF26262F)),
              ),
              color: Color(0xFF0D0D10),
              child: Padding(
                padding: const EdgeInsets.all(20.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: const Color(0xFF1A1A36), borderRadius: BorderRadius.circular(14)),
                          child: const Icon(Icons.storefront_rounded, color: Color(0xFF4F46E5), size: 28),
                        ),
                        const SizedBox(width: 16),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(business?.name ?? 'My Business', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                            Text('GSTIN: ${business?.taxId.isEmpty ?? true ? "Not set" : business?.taxId}  |  Currency: ${business?.currencySymbol}',
                                style: const TextStyle(fontSize: 12, color: Color(0xFF9CA3AF))),
                          ],
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const OfflineSetupScreen()),
                        );
                      },
                      icon: const Icon(Icons.edit_rounded, size: 16),
                      label: const Text('Edit Store Profile', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),

            // Export & Restore sections
            LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 750;
                return Flex(
                  direction: isNarrow ? Axis.vertical : Axis.horizontal,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Export Card
                    Expanded(
                      flex: isNarrow ? 0 : 1,
                      child: Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: const BorderSide(color: Color(0xFF26262F)),
                        ),
                        color: Color(0xFF0D0D10),
                        child: Padding(
                          padding: const EdgeInsets.all(24.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(10)),
                                    child: const Icon(Icons.cloud_download_rounded, color: Color(0xFF16A34A), size: 20),
                                  ),
                                  const SizedBox(width: 10),
                                  const Text('Create Local Backup', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                                ],
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Exports complete catalog, customer history, invoices, and stock movements into a standalone JSON file with SHA256 integrity seal.',
                                style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF), height: 1.4),
                              ),
                              const SizedBox(height: 20),
                              ElevatedButton.icon(
                                onPressed: _isExporting ? null : _handleExport,
                                icon: _isExporting
                                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                    : const Icon(Icons.archive_rounded, size: 18),
                                label: Text(_isExporting ? 'Exporting...' : 'Export Backup Now',
                                    style: const TextStyle(fontWeight: FontWeight.w800)),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Color(0xFF4F46E5),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                              if (_lastExportPath != null) ...[
                                const SizedBox(height: 16),
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(color: Color(0xFF141418), borderRadius: BorderRadius.circular(12)),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text('Latest Export Saved:', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11)),
                                      Text(_lastExportPath!, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                                      if (_lastExportHash != null) ...[
                                        const SizedBox(height: 4),
                                        Text('SHA256: ${_lastExportHash!.substring(0, 16)}...',
                                            style: const TextStyle(fontSize: 10, color: Color(0xFF9CA3AF))),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: isNarrow ? 0 : 20, height: isNarrow ? 20 : 0),

                    // Restore Card
                    Expanded(
                      flex: isNarrow ? 0 : 1,
                      child: Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: const BorderSide(color: Color(0xFF26262F)),
                        ),
                        color: Color(0xFF0D0D10),
                        child: Padding(
                          padding: const EdgeInsets.all(24.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(color: const Color(0xFF291C05), borderRadius: BorderRadius.circular(10)),
                                    child: const Icon(Icons.settings_backup_restore_rounded, color: Color(0xFFD97706), size: 20),
                                  ),
                                  const SizedBox(width: 10),
                                  const Text('Restore from Backup', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                                ],
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Provide the path to a previous backup file. The system will verify file integrity before restoring.',
                                style: TextStyle(fontSize: 12, color: Color(0xFF9CA3AF), height: 1.4),
                              ),
                              const SizedBox(height: 16),
                              TextField(
                                controller: _restorePathCtrl,
                                style: const TextStyle(fontSize: 12),
                                decoration: InputDecoration(
                                  labelText: 'Backup JSON file path',
                                  hintText: 'C:/.../SmartBill_Backup_...json',
                                  isDense: true,
                                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                                ),
                              ),
                              const SizedBox(height: 16),
                              OutlinedButton.icon(
                                onPressed: _handleRestore,
                                icon: const Icon(Icons.restore_page_rounded, size: 18, color: Colors.orange),
                                label: const Text('Verify & Restore', style: TextStyle(fontWeight: FontWeight.w800, color: Colors.orange)),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  side: const BorderSide(color: Colors.orange),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
