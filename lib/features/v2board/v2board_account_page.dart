import 'dart:async';

import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hiddify/core/notification/in_app_notification_controller.dart';
import 'package:hiddify/gen/assets.gen.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'v2board_api.dart';
import 'v2board_models.dart';
import 'v2board_provider.dart';

enum _AuthMode { login, register, forget }

class V2BoardAccountPage extends ConsumerStatefulWidget {
  const V2BoardAccountPage({super.key});

  @override
  ConsumerState<V2BoardAccountPage> createState() => _V2BoardAccountPageState();
}

class _V2BoardAccountPageState extends ConsumerState<V2BoardAccountPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = ref.read(v2boardAccountProvider);
      if (!state.initialized) {
        unawaited(ref.read(v2boardAccountProvider.notifier).initialize());
      } else if (state.guestConfig == null) {
        unawaited(ref.read(v2boardAccountProvider.notifier).loadGuestConfig());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(v2boardAccountProvider);
    if (!account.isLoggedIn) {
      return _AuthView(account: account);
    }
    return _AccountCenterView(account: account);
  }
}

class _AuthView extends ConsumerStatefulWidget {
  final V2BoardAccountState account;

  const _AuthView({required this.account});

  @override
  ConsumerState<_AuthView> createState() => _AuthViewState();
}

class _AuthViewState extends ConsumerState<_AuthView> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _emailCodeController = TextEditingController();
  final _inviteCodeController = TextEditingController();

  _AuthMode _mode = _AuthMode.login;
  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  String? _localError;
  bool _sendingCode = false;
  int _countdown = 0;
  Timer? _countdownTimer;

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    _emailCodeController.dispose();
    _inviteCodeController.dispose();
    super.dispose();
  }

  void _switchMode(_AuthMode mode) {
    if (_mode == mode) return;
    setState(() {
      _mode = mode;
      _localError = null;
    });
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    setState(() => _countdown = 60);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_countdown <= 1) {
        timer.cancel();
        setState(() => _countdown = 0);
      } else {
        setState(() => _countdown--);
      }
    });
  }

  bool _isValidEmail(String email) {
    final at = email.indexOf('@');
    return at > 0 && at < email.length - 2 && email.contains('.', at);
  }

  Future<void> _handleSendCode() async {
    if (_sendingCode || _countdown > 0) return;
    final email = _emailController.text.trim();
    if (!_isValidEmail(email)) {
      setState(() => _localError = '请输入有效的邮箱地址');
      return;
    }
    setState(() {
      _sendingCode = true;
      _localError = null;
    });
    try {
      await ref.read(v2boardAccountProvider.notifier).sendEmailVerify(email);
      if (!mounted) return;
      _startCountdown();
      ref.read(inAppNotificationControllerProvider).showSuccessToast('验证码已发送至邮箱，请查收');
    } on V2BoardApiException catch (e) {
      if (!mounted) return;
      setState(() => _localError = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _localError = e.toString());
    } finally {
      if (mounted) {
        setState(() => _sendingCode = false);
      }
    }
  }

  Future<void> _handleSubmit() async {
    if (widget.account.loading) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final confirmPassword = _confirmPasswordController.text;
    final emailCode = _emailCodeController.text.trim();
    final inviteCode = _inviteCodeController.text.trim();
    final guestConfig = widget.account.guestConfig;

    if (!_isValidEmail(email)) {
      setState(() => _localError = '请输入有效的邮箱地址');
      return;
    }
    if (password.length < 8) {
      setState(() => _localError = '密码长度不能少于 8 位');
      return;
    }
    if (_mode != _AuthMode.login && password != confirmPassword) {
      setState(() => _localError = '两次输入的密码不一致');
      return;
    }
    final needsEmailCode =
        _mode == _AuthMode.forget || (_mode == _AuthMode.register && (guestConfig?.isEmailVerify ?? false));
    if (needsEmailCode && emailCode.isEmpty) {
      setState(() => _localError = '请输入邮箱验证码');
      return;
    }
    if (_mode == _AuthMode.register && (guestConfig?.isInviteForce ?? false) && inviteCode.isEmpty) {
      setState(() => _localError = '当前站点注册需要填写邀请码');
      return;
    }

    setState(() => _localError = null);
    final notifier = ref.read(v2boardAccountProvider.notifier);

    switch (_mode) {
      case _AuthMode.login:
        final ok = await notifier.login(email: email, password: password);
        if (ok && mounted) {
          ref.read(inAppNotificationControllerProvider).showSuccessToast('登录成功，已自动同步订阅');
        }
      case _AuthMode.register:
        final ok = await notifier.register(
          email: email,
          password: password,
          inviteCode: inviteCode,
          emailCode: emailCode,
        );
        if (ok && mounted) {
          ref.read(inAppNotificationControllerProvider).showSuccessToast('注册并登录成功');
        }
      case _AuthMode.forget:
        final ok = await notifier.forgetPassword(email: email, password: password, emailCode: emailCode);
        if (ok && mounted) {
          ref.read(inAppNotificationControllerProvider).showSuccessToast('密码重置成功，请使用新密码登录');
          _passwordController.clear();
          _confirmPasswordController.clear();
          _emailCodeController.clear();
          _switchMode(_AuthMode.login);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final guestConfig = widget.account.guestConfig;
    final showEmailCode =
        _mode == _AuthMode.forget || (_mode == _AuthMode.register && (guestConfig?.isEmailVerify ?? false));
    final errorMessage = _localError ?? widget.account.error;
    final whitelist = guestConfig?.emailWhitelistSuffix ?? const [];

    return Scaffold(
      appBar: AppBar(title: const Text('夜行账号')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: Assets.images.logo.svg(width: 56, height: 56)),
                  const Gap(12),
                  Text(
                    yexingProfileLabel,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const Gap(4),
                  Text(
                    guestConfig?.appDescription?.isNotEmpty == true
                        ? guestConfig!.appDescription!
                        : '夜行专属客户端 · 登录后自动同步订阅',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                  const Gap(20),
                  SegmentedButton<_AuthMode>(
                    segments: const [
                      ButtonSegment(value: _AuthMode.login, label: Text('登录')),
                      ButtonSegment(value: _AuthMode.register, label: Text('注册')),
                      ButtonSegment(value: _AuthMode.forget, label: Text('找回密码')),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (selection) => _switchMode(selection.first),
                  ),
                  const Gap(20),
                  TextField(
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: '邮箱',
                      hintText: whitelist.isNotEmpty ? '支持 ${whitelist.take(2).join(' / ')}' : '请输入邮箱地址',
                      prefixIcon: const Icon(Icons.email_outlined),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (showEmailCode) ...[
                    const Gap(12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _emailCodeController,
                            textInputAction: TextInputAction.next,
                            autocorrect: false,
                            decoration: const InputDecoration(
                              labelText: '邮箱验证码',
                              hintText: '输入验证码',
                              prefixIcon: Icon(Icons.verified_user_outlined),
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const Gap(8),
                        SizedBox(
                          height: 56,
                          child: FilledButton.tonal(
                            onPressed: _sendingCode || _countdown > 0 ? null : _handleSendCode,
                            child: Text(_countdown > 0 ? '${_countdown}s' : (_sendingCode ? '发送中' : '获取验证码')),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const Gap(12),
                  TextField(
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    textInputAction: _mode == _AuthMode.login ? TextInputAction.done : TextInputAction.next,
                    onSubmitted: (_) {
                      if (_mode == _AuthMode.login) unawaited(_handleSubmit());
                    },
                    decoration: InputDecoration(
                      labelText: _mode == _AuthMode.forget ? '新密码' : '密码',
                      hintText: '至少 8 位密码',
                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                      suffixIcon: IconButton(
                        tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                        icon: Icon(_obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                        onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (_mode != _AuthMode.login) ...[
                    const Gap(12),
                    TextField(
                      controller: _confirmPasswordController,
                      obscureText: _obscureConfirm,
                      textInputAction: _mode == _AuthMode.register ? TextInputAction.next : TextInputAction.done,
                      onSubmitted: (_) {
                        if (_mode == _AuthMode.forget) unawaited(_handleSubmit());
                      },
                      decoration: InputDecoration(
                        labelText: '确认密码',
                        hintText: '再次输入密码',
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          tooltip: _obscureConfirm ? '显示密码' : '隐藏密码',
                          icon: Icon(_obscureConfirm ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                          onPressed: () => setState(() => _obscureConfirm = !_obscureConfirm),
                        ),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (_mode == _AuthMode.register) ...[
                    const Gap(12),
                    TextField(
                      controller: _inviteCodeController,
                      textInputAction: TextInputAction.done,
                      autocorrect: false,
                      onSubmitted: (_) => unawaited(_handleSubmit()),
                      decoration: InputDecoration(
                        labelText: (guestConfig?.isInviteForce ?? false) ? '邀请码（必填）' : '邀请码（选填）',
                        hintText: (guestConfig?.isInviteForce ?? false) ? '请输入邀请码' : '可留空',
                        prefixIcon: const Icon(Icons.card_giftcard_outlined),
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (errorMessage != null && errorMessage.isNotEmpty) ...[
                    const Gap(12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        errorMessage,
                        style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onErrorContainer),
                      ),
                    ),
                  ],
                  const Gap(20),
                  FilledButton(
                    onPressed: widget.account.loading ? null : _handleSubmit,
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    child: widget.account.loading
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(
                            switch (_mode) {
                              _AuthMode.login => '登录夜行账号',
                              _AuthMode.register => '注册并登录',
                              _AuthMode.forget => '重置密码',
                            },
                          ),
                  ),
                  const Gap(12),
                  Text(
                    '本客户端已锁定仅使用夜行账号订阅，登录后将自动拉取并激活您的订阅节点。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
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

class _AccountCenterView extends ConsumerStatefulWidget {
  final V2BoardAccountState account;

  const _AccountCenterView({required this.account});

  @override
  ConsumerState<_AccountCenterView> createState() => _AccountCenterViewState();
}

class _AccountCenterViewState extends ConsumerState<_AccountCenterView> {
  int? _purchasingPlanId;
  bool _openingPortal = false;

  Future<void> _handleRefreshAndSync() async {
    await ref.read(v2boardAccountProvider.notifier).refreshAccount(syncSubscription: true, silent: false);
  }

  Future<void> _handleResetSubscription() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重置订阅链接'),
        content: const Text('重置后旧的订阅链接将立即失效，客户端会自动为您同步新的订阅地址。确定要继续吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('确认重置')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(v2boardAccountProvider.notifier).resetSubscriptionLink();
  }

  Future<void> _handleLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('退出后将断开当前代理并清除本地夜行订阅配置。确定退出吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('退出登录')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(v2boardAccountProvider.notifier).logout();
  }

  Future<void> _handleOpenQuickPurchase({int? planId}) async {
    if (_purchasingPlanId != null || _openingPortal) return;
    setState(() {
      if (planId != null) {
        _purchasingPlanId = planId;
      } else {
        _openingPortal = true;
      }
    });
    try {
      await ref.read(v2boardAccountProvider.notifier).openQuickPurchase(planId: planId);
    } finally {
      if (mounted) {
        setState(() {
          _purchasingPlanId = null;
          _openingPortal = false;
        });
      }
    }
  }

  Future<void> _showNoticeDetail(V2BoardNotice notice) async {
    await showDialog<void>(
      context: context,
      builder: (context) {
        final theme = Theme.of(context);
        return AlertDialog(
          title: Text(notice.title),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (notice.createdAt != null) ...[
                  Text(
                    formatUnixTimestamp(notice.createdAt),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const Gap(8),
                ],
                SelectableText(notice.plainContent.isEmpty ? '暂无内容' : notice.plainContent),
              ],
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('关闭'))],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final busy = account.loading || account.syncingSubscription;
    final visiblePlans = [
      for (final plan in account.plans)
        if (plan.show) plan,
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('夜行账号'),
        actions: [
          IconButton(
            tooltip: '刷新并同步订阅',
            onPressed: busy ? null : _handleRefreshAndSync,
            icon: busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync_rounded),
          ),
          const Gap(4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _handleRefreshAndSync,
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildOverviewCard(context, account),
                    const Gap(16),
                    _buildNoticesSection(context, account.notices),
                    const Gap(16),
                    _buildPlansSection(context, visiblePlans),
                    const Gap(24),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverviewCard(BuildContext context, V2BoardAccountState account) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final userInfo = account.userInfo;
    final subscribe = account.subscribe;
    final hasPlan = account.activePlanId != null;
    final balanceText = formatCnyCents(userInfo?.balance ?? 0);
    final commissionCents = userInfo?.commissionBalance ?? 0;

    final (String statusLabel, Color badgeBg, Color badgeFg) = switch ((
      userInfo?.banned ?? false,
      hasPlan,
      account.isExpired,
    )) {
      (true, _, _) => ('账号已封禁', colorScheme.errorContainer, colorScheme.onErrorContainer),
      (false, false, _) => ('未购套餐', colorScheme.secondaryContainer, colorScheme.onSecondaryContainer),
      (false, true, true) => ('套餐已过期', colorScheme.errorContainer, colorScheme.onErrorContainer),
      _ => ('服务正常', colorScheme.primaryContainer, colorScheme.onPrimaryContainer),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: colorScheme.primaryContainer,
                  child: Icon(Icons.person_rounded, color: colorScheme.onPrimaryContainer),
                ),
                const Gap(12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        account.email.isEmpty ? '夜行用户' : account.email,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const Gap(2),
                      Text(
                        '当前套餐：${account.planDisplayName}',
                        style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(20)),
                  child: Text(
                    statusLabel,
                    style: theme.textTheme.labelSmall?.copyWith(color: badgeFg, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const Gap(16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _MetricChip(label: '到期时间', value: formatExpiryStatus(account.expiredAt, hasPlan: hasPlan)),
                _MetricChip(
                  label: '账户余额',
                  value: commissionCents > 0 ? '$balanceText（佣金 ${formatCnyCents(commissionCents)}）' : balanceText,
                ),
                _MetricChip(
                  label: '剩余流量',
                  value: account.totalBytes > 0 ? formatTrafficBytes(account.remainingBytes) : '暂无流量',
                ),
              ],
            ),
            const Gap(16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '流量使用：${(account.usageRatio * 100).round()}%${subscribe?.resetDay != null ? '（每月 ${subscribe!.resetDay} 日重置）' : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
                Text(
                  '${formatTrafficBytes(account.usedBytes)} / ${formatTrafficBytes(account.totalBytes)}',
                  style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const Gap(6),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: account.usageRatio,
                minHeight: 8,
                color: account.usageRatio >= 0.9 ? colorScheme.error : colorScheme.primary,
              ),
            ),
            const Gap(16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: account.loading || account.syncingSubscription ? null : _handleRefreshAndSync,
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: Text(account.syncingSubscription ? '正在同步…' : '同步订阅'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => context.goNamed('home'),
                  icon: const Icon(Icons.power_settings_new_rounded, size: 18),
                  label: const Text('去连接'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _openingPortal ? null : () => _handleOpenQuickPurchase(),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: Text(_openingPortal ? '跳转中…' : '免密进官网'),
                ),
                OutlinedButton.icon(
                  onPressed: account.loading || account.syncingSubscription ? null : _handleResetSubscription,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('重置订阅链接'),
                ),
                OutlinedButton.icon(
                  onPressed: _handleLogout,
                  icon: Icon(Icons.logout_rounded, size: 18, color: colorScheme.error),
                  label: Text('退出登录', style: TextStyle(color: colorScheme.error)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoticesSection(BuildContext context, List<V2BoardNotice> notices) {
    final theme = Theme.of(context);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text('站点公告', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
          ),
          if (notices.isEmpty)
            const ListTile(
              leading: Icon(Icons.campaign_outlined),
              title: Text('暂无站点公告'),
            )
          else
            for (final notice in notices)
              ListTile(
                leading: const Icon(Icons.campaign_outlined),
                title: Text(notice.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  notice.plainContent.isEmpty
                      ? formatUnixTimestamp(notice.createdAt, dateOnly: true)
                      : notice.plainContent,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => unawaited(_showNoticeDetail(notice)),
              ),
        ],
      ),
    );
  }

  Widget _buildPlansSection(BuildContext context, List<V2BoardPlan> plans) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('套餐列表', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
              Text(
                '一键免密跳转官网购买',
                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const Gap(8),
        if (plans.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('暂无可购买套餐，可点击上方“免密进官网”查看'),
            ),
          )
        else
          for (final plan in plans) ...[
            _buildPlanCard(context, plan),
            const Gap(10),
          ],
      ],
    );
  }

  Widget _buildPlanCard(BuildContext context, V2BoardPlan plan) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final prices = plan.availablePrices;
    final isPurchasing = _purchasingPlanId == plan.id;
    final isCurrent = widget.account.activePlanId == plan.id;

    return Card(
      shape: isCurrent
          ? RoundedRectangleBorder(
              side: BorderSide(color: colorScheme.primary, width: 1.5),
              borderRadius: BorderRadius.circular(12),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(plan.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                          if (isCurrent)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '当前套餐',
                                style: theme.textTheme.labelSmall?.copyWith(color: colorScheme.onPrimaryContainer),
                              ),
                            ),
                        ],
                      ),
                      const Gap(6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(
                            plan.transferEnableGb > 0 ? '${plan.transferEnableGb} GB 流量' : '流量以官网为准',
                            style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                          if (plan.speedLimitMbps != null && plan.speedLimitMbps! > 0)
                            Text(
                              '· 限速 ${plan.speedLimitMbps} Mbps',
                              style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  onPressed: _purchasingPlanId != null || _openingPortal
                      ? null
                      : () => _handleOpenQuickPurchase(planId: plan.id),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: Text(isPurchasing ? '跳转中…' : (isCurrent ? '续费' : '购买')),
                ),
              ],
            ),
            if (plan.plainContent.isNotEmpty) ...[
              const Gap(10),
              Text(
                plan.plainContent,
                style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant, height: 1.45),
              ),
            ],
            if (prices.isNotEmpty) ...[
              const Gap(10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final price in prices)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${price.label} ${formatCnyCents(price.priceCents)}',
                        style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetricChip extends StatelessWidget {
  final String label;
  final String value;

  const _MetricChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: theme.textTheme.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant)),
          const Gap(2),
          Text(value, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
