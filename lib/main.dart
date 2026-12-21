import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'config/colors.dart';
import 'features/app_update/android_update_prompt.dart';
import 'features/capabilities/data/capability_cloud_sync.dart';
import 'features/capabilities/presentation/ui_extension_slot.dart';
import 'pages/email_login_page.dart';
import 'pages/home_page.dart';
import 'pages/pi_settings_page.dart';
import 'pages/pi_login_page.dart';
import 'services/account_backup.dart';
import 'services/account_storage.dart';
import 'services/pi_profile_store.dart';
import 'services/product_messages.dart';
import 'widgets/pi_login_form.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.portraitUp,
  ]);
  CapabilityCloudSync.instance.useBetaSessions();
  AccountStorage.select(null);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'π',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh')],
      localizationsDelegates: const [
        quill.FlutterQuillLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.accent,
          dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
        ),
        textSelectionTheme: const TextSelectionThemeData(
          cursorColor: Colors.black,
          selectionColor: Color(0x33202020),
          selectionHandleColor: Colors.black,
        ),
        scaffoldBackgroundColor: AppColors.notebookPaper,
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          systemOverlayStyle: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.dark,
          ),
        ),
      ),
      navigatorObservers: [androidUpdateNavigator],
      builder: (_, child) =>
          UiExtensionHost(child: AndroidUpdatePrompt(child: child!)),
      home: const _BetaEntry(),
    );
  }
}

class _BetaEntry extends StatefulWidget {
  const _BetaEntry();

  @override
  State<_BetaEntry> createState() => _BetaEntryState();
}

class _BetaEntryState extends State<_BetaEntry> with WidgetsBindingObserver {
  final _cloud = CapabilityCloudSync.instance;
  AccountStorage? _workspace;
  AccountStorage? _validating;
  bool _opening = true;
  bool _restoreError = false;
  bool _starting = false;
  bool _restoreQueued = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cloud.emailSessionRevision.addListener(_sessionChanged);
    unawaited(_enter());
  }

  @override
  void dispose() {
    _cloud.emailSessionRevision.removeListener(_sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _enter() async {
    if (_starting || _restoreQueued || _workspace != null) return;
    _starting = true;
    try {
      await AccountStorage.settled;
      final account = await _cloud.betaAccountId;
      if (!mounted) return;
      if (account == null) {
        setState(() {
          _opening = false;
          _restoreError = false;
        });
        return;
      }
      AccountStorage.select(account);
      final workspace = AccountStorage.current;
      await AccountBackup.applyPendingRestore();
      if (!mounted) return;
      if (account != await _cloud.betaAccountId) {
        AccountStorage.select(null);
        if (mounted) setState(() => _opening = false);
        return;
      }
      if (!mounted) return;
      setState(() {
        _workspace = workspace;
        _opening = false;
        _restoreError = false;
      });
      unawaited(PiProfileStore.instance.refresh());
      final messages = ProductMessages.instance;
      unawaited(messages.selectAccount(account));
      unawaited(messages.refresh());
      unawaited(_validate());
    } catch (_) {
      if (mounted) {
        AccountStorage.select(null);
        setState(() {
          _opening = false;
          _restoreError = true;
        });
      }
    } finally {
      _starting = false;
    }
  }

  Future<void> _validate() async {
    final workspace = _workspace;
    if (workspace == null || _validating == workspace) return;
    _validating = workspace;
    try {
      if (!await _cloud.validateEmailSession()) {
        _closeWorkspace(workspace);
      }
    } catch (_) {
      // Keep the local workspace available while the network is unavailable.
    } finally {
      if (_validating == workspace) _validating = null;
    }
  }

  void _sessionChanged() {
    final workspace = _workspace;
    if (workspace != null) unawaited(_verifyLocalAccount(workspace));
  }

  Future<void> _verifyLocalAccount(AccountStorage workspace) async {
    if (await _cloud.betaAccountId != workspace.accountId) {
      _closeWorkspace(workspace);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _workspace == null) {
      return;
    }
    unawaited(_validate());
    unawaited(PiProfileStore.instance.refresh());
  }

  void _closeWorkspace(AccountStorage workspace, {bool restoreQueued = false}) {
    // The settings callback and session notification may arrive in either
    // order. Never let a late callback close a subsequent login.
    if (!mounted || _workspace != workspace) return;
    _workspace = null;
    FocusManager.instance.primaryFocus?.unfocus();
    ScaffoldMessenger.of(context).clearSnackBars();
    Navigator.of(context).popUntil((route) => route.isFirst);
    unawaited(PiProfileStore.instance.clear());
    unawaited(ProductMessages.instance.selectAccount(null));
    AccountStorage.select(null);
    setState(() {
      _restoreQueued = restoreQueued;
    });
  }

  Future<void> _recover() async {
    final authenticated = await showPiLoginForm(
      context,
      name: '/pi/auth/email',
      builder: (context) => EmailLoginPage(
        asDialog: true,
        onAuthenticated: () => Navigator.pop(context, true),
      ),
    );
    if (authenticated && mounted) await _enter();
  }

  Future<bool> _openAccount({required bool data}) async {
    final workspace = _workspace;
    if (workspace == null) return false;
    final account = await _cloud.betaAccountId;
    if (!mounted || _workspace != workspace) return false;
    if (account != workspace.accountId) {
      _closeWorkspace(workspace);
      return false;
    }
    void restored()=>_closeWorkspace(workspace,restoreQueued:true);
    unawaited(Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: RouteSettings(name:data?'/pi/settings/data':PiSettingsPage.routeName),
        builder: (_) => data?PiDataPage(onRestoreQueued:restored):PiSettingsPage(
          onSignOut: () => _closeWorkspace(workspace),
          onRestoreQueued: restored,
        ),
      ),
    ));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (_opening) return const Scaffold();
    if (_restoreQueued || _restoreError) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_restoreError ? '暂时无法打开本机资料' : '备份已就绪。重新打开 π 后开始恢复。'),
              const SizedBox(height: 16),
              if (_restoreError)
                FilledButton(onPressed: _enter, child: const Text('重试'))
              else
                FilledButton(
                  onPressed: SystemNavigator.pop,
                  child: const Text('关闭 π'),
                ),
            ],
          ),
        ),
      );
    }
    if (_workspace == null) {
      return PiLoginPage(
        redeemInvite: _cloud.redeemInvitation,
        openEmailRecovery: _recover,
        onAuthenticated: _enter,
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 240),
      builder: (_, value, child) => Opacity(opacity: value, child: child),
      child: HomePage(
        key: ObjectKey(_workspace),
        onOpenAccount: () => unawaited(_openAccount(data:false)),
        openSettingsPage:_openAccount,
        accountProfile: PiProfileStore.instance,
      ),
    );
  }
}
