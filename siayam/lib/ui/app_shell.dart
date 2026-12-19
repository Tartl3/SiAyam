import 'package:flutter/material.dart';

import '../data/app_db.dart';
import '../data/db_backup.dart';
import '../data/models.dart';
import 'ledger_screen.dart';
import 'pos_screen.dart';
import 'recap_screen.dart';
import 'warehouse_screen.dart';

const _brandRed = Color(0xFFC51D1C);
const _logoAsset = 'assets/logo.png';

class SiAyamApp extends StatelessWidget {
  const SiAyamApp({super.key, this.db});

  /// Optional injected DB for widget tests.
  final AppDb? db;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SiAyam POS',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepOrange),
        dialogTheme: const DialogThemeData(
          insetPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        ),
        snackBarTheme: const SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
        ),
        inputDecorationTheme: const InputDecorationTheme(
          floatingLabelBehavior: FloatingLabelBehavior.always,
        ),
      ),
      home: AppShell(injectedDb: db),
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key, this.injectedDb});

  final AppDb? injectedDb;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  AppDb? _db;
  AppMode? _appMode;
  Object? _initError;
  int _tabIndex = 0;
  int _refreshTick = 0;

  @override
  void initState() {
    super.initState();
    _initDb();
  }

  Future<void> _initDb() async {
    try {
      final minSplash = widget.injectedDb == null
          ? Future<void>.delayed(const Duration(milliseconds: 900))
          : Future<void>.value();
      final db = widget.injectedDb ?? await AppDb.open();
      final mode = await db.getAppMode();
      await minSplash;
      if (!mounted) return;
      setState(() {
        _db = db;
        _appMode = mode;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _initError = e);
    }
  }

  Future<void> _selectAppMode(AppMode mode) async {
    final db = _db;
    if (db == null) return;
    await db.setAppMode(mode);
    if (!mounted) return;
    setState(() {
      _appMode = mode;
      _refreshTick++;
    });
  }

  @override
  void dispose() {
    if (widget.injectedDb == null) {
      _db?.close();
    }
    super.dispose();
  }

  Future<void> _handleRestoreDatabase(String backupPath) async {
    final current = _db;
    if (current == null) return;
    final livePath = current.dbPath;
    await restoreDatabaseFile(
      backupPath: backupPath,
      liveDbPath: livePath,
      closeLiveDb: current.close,
    );
    final reopened = await AppDb.open(path: livePath);
    final mode = await reopened.getAppMode();
    if (!mounted) return;
    setState(() {
      _db = reopened;
      _appMode = mode;
      _refreshTick++;
    });
  }

  void _bumpRefresh() => setState(() => _refreshTick++);

  @override
  Widget build(BuildContext context) {
    if (_initError != null) {
      return Scaffold(
        body: Center(child: Text('Gagal membuka database: $_initError')),
      );
    }
    final db = _db;
    if (db == null) {
      return _buildOpeningScreen();
    }
    final appMode = _appMode;
    if (appMode == null) {
      return _buildModeChooser(context);
    }

    final isOutlet = appMode == AppMode.outlet;
    final stockLabel = isOutlet ? 'Stok' : 'Gudang';
    final stockIcon =
        isOutlet ? Icons.inventory_2_outlined : Icons.warehouse_outlined;
    final stockSelectedIcon = isOutlet ? Icons.inventory_2 : Icons.warehouse;

    final pages = [
      PosScreen(
        db: db,
        appMode: appMode,
        refreshTick: _refreshTick,
        onDataChanged: _bumpRefresh,
      ),
      RecapScreen(
        db: db,
        refreshTick: _refreshTick,
      ),
      WarehouseScreen(
        db: db,
        appMode: appMode,
        refreshTick: _refreshTick,
        onDataChanged: _bumpRefresh,
        onAppModeChanged: _selectAppMode,
        onRestoreDatabase: _handleRestoreDatabase,
      ),
      LedgerScreen(
        db: db,
        refreshTick: _refreshTick,
      ),
    ];

    final wide = MediaQuery.sizeOf(context).width >= 680;
    // Keep PosScreen mounted offstage to preserve cart state; mount Rekap/Gudang/Gabungan only when active
    // so hidden tabs never run DB reloads or layout during keyboard animations.
    final bodyStack = Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: _tabIndex != 0,
          child: TickerMode(enabled: _tabIndex == 0, child: pages[0]),
        ),
        if (_tabIndex == 1) pages[1],
        if (_tabIndex == 2) pages[2],
        if (_tabIndex == 3) pages[3],
      ],
    );

    void selectTab(int i) {
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() => _tabIndex = i);
    }

    if (wide) {
      return Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              NavigationRail(
                selectedIndex: _tabIndex,
                onDestinationSelected: selectTab,
                labelType: NavigationRailLabelType.all,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.asset(_logoAsset, width: 34, height: 34),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'SiAyam',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                destinations: [
                  const NavigationRailDestination(
                    icon: Icon(Icons.point_of_sale_outlined),
                    selectedIcon: Icon(Icons.point_of_sale),
                    label: Text('Kasir'),
                  ),
                  const NavigationRailDestination(
                    icon: Icon(Icons.analytics_outlined),
                    selectedIcon: Icon(Icons.analytics),
                    label: Text('Rekap'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(stockIcon),
                    selectedIcon: Icon(stockSelectedIcon),
                    label: Text(stockLabel),
                  ),
                  const NavigationRailDestination(
                    icon: Icon(Icons.table_chart_outlined),
                    selectedIcon: Icon(Icons.table_chart),
                    label: Text('Gabungan'),
                  ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: bodyStack),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      body: SafeArea(child: bodyStack),
      bottomNavigationBar: NavigationBar(
        height: 64,
        selectedIndex: _tabIndex,
        onDestinationSelected: selectTab,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.point_of_sale_outlined),
            selectedIcon: Icon(Icons.point_of_sale),
            label: 'Kasir',
          ),
          const NavigationDestination(
            icon: Icon(Icons.analytics_outlined),
            selectedIcon: Icon(Icons.analytics),
            label: 'Rekap',
          ),
          NavigationDestination(
            icon: Icon(stockIcon),
            selectedIcon: Icon(stockSelectedIcon),
            label: stockLabel,
          ),
          const NavigationDestination(
            icon: Icon(Icons.table_chart_outlined),
            selectedIcon: Icon(Icons.table_chart),
            label: 'Gabungan',
          ),
        ],
      ),
    );
  }

  Widget _buildOpeningScreen() {
    return Scaffold(
      backgroundColor: _brandRed,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(_logoAsset, width: 200, height: 200),
            const SizedBox(height: 16),
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModeChooser(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Image.asset(_logoAsset, width: 92, height: 92),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Selamat Datang di SiAyam',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Pilih jenis perangkat ini sebelum mulai:',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(height: 24),
                  _modeCard(
                    context,
                    icon: Icons.storefront,
                    title: 'Outlet',
                    subtitle:
                        'Kasir cepat, rekap shift, stok harian sederhana (ayam mentah, box sambal, dll) & menu tanpa gudang rumit.',
                    onTap: () => _selectAppMode(AppMode.outlet),
                  ),
                  const SizedBox(height: 12),
                  _modeCard(
                    context,
                    icon: Icons.warehouse,
                    title: 'Kitchen Center',
                    subtitle:
                        'Dapur pusat lengkap: gudang bahan L0, resep prep L1, menu HPP, riwayat belanja, kasir & rekap.',
                    onTap: () => _selectAppMode(AppMode.kitchenCenter),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Mode ini bisa diubah kapan saja melalui Pengaturan.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _modeCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: cs.primaryContainer,
                foregroundColor: cs.onPrimaryContainer,
                child: Icon(icon, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}
