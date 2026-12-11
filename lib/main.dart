import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'config/colors.dart';
import 'features/app_update/android_update_prompt.dart';
import 'features/capabilities/data/capability_cloud_sync.dart';
import 'pages/email_login_page.dart';
import 'pages/home_page.dart';
import 'pages/pi_account_page.dart';
import 'pages/pi_login_page.dart';
import 'services/account_backup.dart';
import 'services/account_storage.dart';
import 'services/pi_profile_store.dart';
import 'services/product_messages.dart';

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
      builder: (_, child) => AndroidUpdatePrompt(child: child!),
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
  String? _account;
  bool _opening = true;
  bool _restoreError = false;
  bool _starting = false;
  bool _validating = false;
  bool _reopen = false;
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
    if (_starting || _reopen) return;
    _starting = true;
    try {
      final account = await _cloud.betaAccountId;
      if (!mounted) return;
      if (account == null) {
        setState(() => _opening = false);
        return;
      }
      AccountStorage.select(account);
      await AccountBackup.applyPendingRestore();
      if (!mounted) return;
      setState(() {
        _account = account;
        _opening = false;
        _restoreError = false;
      });
      unawaited(PiProfileStore.instance.refresh());
      unawaited(_openProductMessages(account));
      unawaited(_validate());
    } catch (_) {
      if (mounted) {
        setState(() {
          _opening = false;
          _restoreError = true;
        });
      }
    } finally {
      _starting = false;
    }
  }

  Future<void> _openProductMessages(String account) async {
    final messages = ProductMessages.instance;
    await messages.selectAccount(account);
    if (mounted && _account == account && !_reopen) await messages.refresh();
  }

  Future<void> _validate() async {
    if (_account == null || _validating || _reopen) return;
    _validating = true;
    try {
      if (!await _cloud.validateEmailSession() && mounted && !_reopen) {
        _closeWorkspace();
      }
    } catch (_) {
      // Keep the local workspace available while the network is unavailable.
    } finally {
      _validating = false;
    }
  }

  void _sessionChanged() {
    if (_account != null) unawaited(_verifyLocalAccount());
  }

  Future<void> _verifyLocalAccount() async {
    final id = await _cloud.betaAccountId;
    if (mounted && !_reopen && id != _account) _closeWorkspace();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _account == null || _reopen) {
      return;
    }
    unawaited(_validate());
    unawaited(PiProfileStore.instance.refresh());
    unawaited(ProductMessages.instance.refresh());
  }

  void _closeWorkspace({bool restoreQueued = false}) {
    if (_reopen) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    unawaited(PiProfileStore.instance.clear());
    unawaited(ProductMessages.instance.selectAccount(null));
    AccountStorage.select(null);
    setState(() {
      _account = null;
      _reopen = true;
      _restoreQueued = restoreQueued;
    });
  }

  Future<void> _recover() async {
    final authenticated = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/pi/auth/email'),
        builder: (context) =>
            EmailLoginPage(onAuthenticated: () => Navigator.pop(context, true)),
      ),
    );
    if (authenticated == true && mounted) await _enter();
  }

  Future<void> _openAccount() async {
    final account = await _cloud.betaAccountId;
    if (!mounted || _reopen) return;
    if (account == null || account != _account) {
      _closeWorkspace();
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        settings: const RouteSettings(name: '/pi/account'),
        builder: (_) => PiAccountPage(
          onSignOut: _closeWorkspace,
          onRestoreQueued: () => _closeWorkspace(restoreQueued: true),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_opening) return const Scaffold();
    if (_reopen || _restoreError) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _restoreError
                    ? '暂时无法打开本机资料'
                    : _restoreQueued
                    ? '备份已就绪。重新打开 π 后开始恢复。'
                    : '重新打开 π 后可登录账号。',
              ),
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
    if (_account == null) {
      return PiLoginPage(
        redeemInvite: _cloud.redeemInvitation,
        openEmailRecovery: _recover,
        onAuthenticated: () => unawaited(_enter()),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 240),
      builder: (_, value, child) => Opacity(opacity: value, child: child),
      child: HomePage(
        key: ValueKey(_account),
        onOpenAccount: () => unawaited(_openAccount()),
        accountProfile: PiProfileStore.instance,
      ),
    );
  }
}
