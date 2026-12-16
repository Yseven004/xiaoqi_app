import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/pi_settings_ui.dart';
import '../services/pi_profile_store.dart';
import '../widgets/login_input_focus.dart';
import '../widgets/pi_profile_avatar.dart';

class PiProfileEditorPage extends StatefulWidget {
  const PiProfileEditorPage({super.key, required this.profiles});

  final PiProfileStore profiles;

  @override
  State<PiProfileEditorPage> createState() => _PiProfileEditorPageState();
}

class _PiProfileEditorPageState extends State<PiProfileEditorPage>
    with WidgetsBindingObserver, LoginInputFocus<PiProfileEditorPage> {
  static final _nicknameControls = RegExp(
    r'[\p{Cc}\p{Zl}\p{Zp}]',
    unicode: true,
  );
  final _nicknameFocus = FocusNode();
  late PiProfile _baseProfile = widget.profiles.value;
  late String _savedNickname = _baseProfile.nickname;
  late final _nickname = TextEditingController(text: _savedNickname);
  late int _revision = _baseProfile.revision;
  late Uint8List? _avatar = _baseProfile.avatarBytes;
  bool _nicknameEdited = false;
  bool _picking = false;
  bool _saving = false;
  bool _loading = true;
  bool _conflict = false;
  String? _feedback;

  bool get _busy => _picking || _saving || _loading;
  bool get _avatarEdited => !identical(_avatar, _baseProfile.avatarBytes);
  bool get _canSave =>
      !_busy && (_conflict || _nicknameEdited || _avatarEdited);

  @override
  Iterable<(FocusNode, TextEditingController)> get loginFields => [
    (_nicknameFocus, _nickname),
  ];

  @override
  void initState() {
    super.initState();
    widget.profiles.addListener(_adoptFreshProfile);
    _nicknameFocus.addListener(_adoptFreshProfile);
    unawaited(_restoreSelection());
  }

  @override
  void dispose() {
    widget.profiles.removeListener(_adoptFreshProfile);
    _nicknameFocus.removeListener(_adoptFreshProfile);
    _nicknameFocus.dispose();
    _nickname.dispose();
    super.dispose();
  }

  void _adoptFreshProfile() {
    final latest = widget.profiles.value;
    if (_busy ||
        _conflict ||
        _nicknameEdited ||
        _avatarEdited ||
        _nicknameFocus.hasFocus ||
        latest.revision <= _revision) {
      return;
    }
    setState(() {
      _baseProfile = latest;
      _savedNickname = latest.nickname;
      _nickname.text = latest.nickname;
      _avatar = latest.avatarBytes;
      _revision = latest.revision;
    });
  }

  Future<void> _restoreSelection() async {
    try {
      final recovered = await widget.profiles.takeRecoveredAvatar();
      if (!mounted || recovered == null) return;
      setState(() {
        _nickname.text = recovered.nickname;
        _nicknameEdited = recovered.nicknameEdited;
        if (!_nicknameEdited) _savedNickname = recovered.nickname.trim();
        _avatar = recovered.avatarBytes;
        _revision = recovered.revision;
        _feedback = '已恢复上次选择的头像，请确认后点完成';
      });
    } on StateError {
      if (mounted) setState(() => _feedback = '账号已切换，请返回后重新编辑');
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        _adoptFreshProfile();
      }
    }
  }

  Future<void> _chooseAvatar() async {
    if (_busy || ModalRoute.of(context)?.isCurrent != true) return;
    _nicknameFocus.unfocus();
    setState(() => _picking = true);
    try {
      final avatar = await widget.profiles.pickAvatar(
        nickname: _nickname.text,
        nicknameEdited: _nicknameEdited,
        revision: _revision,
      );
      if (!mounted || avatar == null) return;
      setState(() {
        _avatar = avatar;
        if (!_conflict) _feedback = null;
      });
    } catch (_) {
      if (mounted) setState(() => _feedback = '无法读取头像，请重新选图');
    } finally {
      if (mounted) {
        setState(() => _picking = false);
        _adoptFreshProfile();
      }
    }
  }

  Future<void> _refreshAfterConflict() async {
    final loaded = await widget.profiles.refresh();
    if (!mounted) return;
    setState(() {
      if (!loaded) {
        _feedback = '资料已在其他设备更新。草稿已保留，请稍后点完成';
        return;
      }
      final latest = widget.profiles.value;
      if (!_nicknameEdited) _nickname.text = latest.nickname;
      if (!_avatarEdited) _avatar = latest.avatarBytes;
      _baseProfile = latest;
      _savedNickname = latest.nickname;
      _nicknameEdited = _nickname.text.trim() != _savedNickname;
      _revision = latest.revision;
      _conflict = false;
      _feedback = _nicknameEdited || _avatarEdited
          ? '已读取其他设备更新，请确认草稿后再点完成'
          : '已读取其他设备更新';
    });
  }

  Future<void> _save() async {
    if (!_canSave) return;
    _nicknameFocus.unfocus();
    final nickname = _nickname.text.trim();
    if (nickname.length > PiProfile.maxNicknameCodeUnits ||
        nickname.characters.length > PiProfile.maxNicknameLength ||
        _nicknameControls.hasMatch(nickname)) {
      setState(() => _feedback = '昵称须在 24 个字以内，请去掉换行和控制字符');
      return;
    }
    setState(() {
      _saving = true;
      _feedback = null;
    });
    try {
      if (_conflict) {
        await _refreshAfterConflict();
        return;
      }
      await widget.profiles.save(
        PiProfile(
          nickname: nickname,
          avatarBytes: _avatar,
          revision: _revision,
        ),
      );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } on PiProfileConflict {
      if (mounted) {
        setState(() => _conflict = true);
        await _refreshAfterConflict();
      }
    } catch (_) {
      if (mounted) setState(() => _feedback = '暂时无法保存，草稿已保留。请稍后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const background = settingsGround,
        fieldBackground = Colors.white,
        actionInk = Color(0xff191919);
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: const BorderSide(color: settingsEdge),
    );

    return PopScope(
      canPop: !_picking && !_saving,
      child: Scaffold(
        backgroundColor: background,
        appBar: settingsBar(
          context,
          '个人资料',
          actions: [
            SizedBox(
              width: 80,
              child: TextButton(
                onPressed: _canSave ? _save : null,
                style: TextButton.styleFrom(foregroundColor: actionInk),
                child: const Text('完成'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
                children: [
                  Center(
                    child: Tooltip(
                      message: '更换头像',
                      child: Semantics(
                        button: true,
                        enabled: !_busy,
                        child: Stack(
                          alignment: Alignment.bottomRight,
                          children: [
                            PiProfileAvatar(
                              profile: PiProfile(
                                nickname: _nickname.text.trim(),
                                avatarBytes: _avatar,
                              ),
                              size: 96,
                            ),
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: actionInk,
                                shape: BoxShape.circle,
                                border: Border.all(color: background, width: 2),
                              ),
                              child: Icon(
                                Icons.photo_camera_rounded,
                                size: 18,
                                color: Colors.white,
                              ),
                            ),
                            Positioned.fill(
                              child: Material(
                                type: MaterialType.transparency,
                                child: InkWell(
                                  customBorder: const CircleBorder(),
                                  splashFactory: NoSplash.splashFactory,
                                  highlightColor: Colors.transparent,
                                  onTap: _busy ? null : _chooseAvatar,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      start: 16,
                      bottom: 10,
                    ),
                    child: ExcludeSemantics(
                      child: Text('昵称', style: theme.textTheme.titleMedium),
                    ),
                  ),
                  Semantics(
                    label: '昵称',
                    child: TextField(
                      focusNode: _nicknameFocus,
                      controller: _nickname,
                      enabled: !_busy,
                      maxLength: PiProfile.maxNicknameLength,
                      textInputAction: TextInputAction.done,
                      onTapOutside: (_) => _nicknameFocus.unfocus(),
                      onChanged: (text) => setState(
                        () => _nicknameEdited = text.trim() != _savedNickname,
                      ),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: fieldBackground,
                        hintText: 'π 用户',
                        counterText: '',
                        suffixText:
                            '${_nickname.text.characters.length} / ${PiProfile.maxNicknameLength}',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 18,
                        ),
                        border: fieldBorder,
                        enabledBorder: fieldBorder,
                        suffixStyle: const TextStyle(
                          fontSize: 13,
                          color: settingsMuted,
                        ),
                        focusedBorder: fieldBorder.copyWith(
                          borderSide: BorderSide(color: actionInk),
                        ),
                      ),
                    ),
                  ),
                  if ((_saving ? '正在保存…' : _feedback) case final feedback?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          feedback,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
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
}
