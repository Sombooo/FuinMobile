import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'i18n/fuin_i18n.dart';
import 'services/native_bridge.dart';
import 'state/vault_controller.dart';
import 'theme/fuin_theme.dart';
import 'ui/screens/lock_screen.dart';
import 'ui/screens/vault_screen.dart';
import 'ui/widgets/fuin_dialogs.dart';
import 'ui/widgets/fuin_toast.dart';

class FuinApp extends StatefulWidget {
  const FuinApp({
    super.key,
    this.themeController,
    this.i18nController,
    this.vaultController,
  });

  final FuinThemeController? themeController;
  final FuinI18nController? i18nController;
  final FuinVaultController? vaultController;

  @override
  State<FuinApp> createState() => _FuinAppState();
}

class _FuinAppState extends State<FuinApp> with WidgetsBindingObserver {
  late final FuinThemeController _themeController;
  late final FuinI18nController _i18nController;
  late final FuinVaultController _vaultController;
  late final bool _ownsThemeController;
  late final bool _ownsI18nController;
  late final bool _ownsVaultController;
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsThemeController = widget.themeController == null;
    _ownsI18nController = widget.i18nController == null;
    _ownsVaultController = widget.vaultController == null;
    _themeController = widget.themeController ?? FuinThemeController();
    _i18nController = widget.i18nController ?? FuinI18nController();
    _vaultController = widget.vaultController ??
        FuinVaultController(
          themeController: _themeController,
          i18nController: _i18nController,
        );
    FuinNativeBridge.setOnScreenOffHandler(_vaultController.handleScreenOff);
    unawaited(_vaultController.init());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _vaultController.handleAppLifecycle(state);
  }

  @override
  void dispose() {
    FuinNativeBridge.setOnScreenOffHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsVaultController) _vaultController.dispose();
    if (_ownsThemeController) _themeController.dispose();
    if (_ownsI18nController) _i18nController.dispose();
    super.dispose();
  }

  Future<void> _showRecoveryModalOnCreate(String recoveryKey) async {
    await WidgetsBinding.instance.endOfFrame;
    final navCtx = _navKey.currentContext;
    if (navCtx == null || !navCtx.mounted) return;
    await showFuinRecoveryKeyDialog(
      context: navCtx,
      controller: _vaultController,
      i18n: _i18nController,
      recoveryKey: recoveryKey,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        _themeController,
        _i18nController,
        _vaultController,
      ]),
      builder: (BuildContext context, Widget? child) {
        return MaterialApp(
          navigatorKey: _navKey,
          debugShowCheckedModeBanner: false,
          title: 'Fuin',
          themeMode: _themeController.mode,
          theme: FuinTheme.build(FuinColors.light, Brightness.light),
          darkTheme: FuinTheme.build(FuinColors.dark, Brightness.dark),
          builder: (BuildContext ctx, Widget? appChild) {
            return FuinToastHost(
              child: appChild ?? const SizedBox.shrink(),
            );
          },
          home: !_vaultController.initialized
              ? Builder(
                  builder: (BuildContext ctx) => Scaffold(
                    backgroundColor: ctx.fuin.bg,
                    body: Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: ctx.fuin.accent,
                        ),
                      ),
                    ),
                  ),
                )
              : (_vaultController.mode == FuinAppMode.vault
                  ? VaultScreen(
                      controller: _vaultController,
                      i18n: _i18nController,
                      themeController: _themeController,
                    )
                  : LockScreen(
                      controller: _vaultController,
                      i18n: _i18nController,
                      themeController: _themeController,
                      onVaultCreatedWithRecovery: _showRecoveryModalOnCreate,
                    )),
        );
      },
    );
  }
}
