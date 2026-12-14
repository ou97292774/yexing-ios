import 'dart:async';
import 'dart:convert';

import 'package:hiddify/core/notification/in_app_notification_controller.dart';
import 'package:hiddify/features/connection/notifier/connection_notifier.dart';
import 'package:hiddify/features/profile/data/profile_data_providers.dart';
import 'package:hiddify/features/profile/model/profile_entity.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'v2board_api.dart';
import 'v2board_models.dart';

final v2boardApiClientProvider = Provider<V2BoardApiClient>((ref) => V2BoardApiClient());

final v2boardAccountProvider = NotifierProvider<V2BoardAccountNotifier, V2BoardAccountState>(
  V2BoardAccountNotifier.new,
);

class V2BoardAccountNotifier extends Notifier<V2BoardAccountState> {
  V2BoardApiClient get _api => ref.read(v2boardApiClientProvider);
  InAppNotificationController get _notify => ref.read(inAppNotificationControllerProvider);

  @override
  V2BoardAccountState build() => const V2BoardAccountState();

  Future<V2BoardSession?> _loadSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(yexingSessionPrefKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final session = V2BoardSession.fromJson(Map<String, dynamic>.from(decoded));
      return session.authData.isEmpty ? null : session;
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveSession(V2BoardSession? session) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (session == null) {
        await prefs.remove(yexingSessionPrefKey);
      } else {
        await prefs.setString(yexingSessionPrefKey, jsonEncode(session.toJson()));
      }
    } catch (_) {}
  }

  Future<void> initialize() async {
    if (state.initialized) return;
    final session = await _loadSession();
    state = state.copyWith(initialized: true, session: session);
    unawaited(loadGuestConfig());
    if (session != null) {
      await refreshAccount(syncSubscription: true, silent: true);
    } else {
      await _clearAllProfiles();
    }
  }

  Future<void> loadGuestConfig() async {
    try {
      final config = await _api.fetchGuestConfig();
      state = state.copyWith(guestConfig: config);
    } catch (_) {}
  }

  Future<void> sendEmailVerify(String email) async {
    await _api.sendEmailVerify(email);
  }

  Future<bool> login({required String email, required String password}) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final session = await _api.login(email: email, password: password);
      await _saveSession(session);
      state = state.copyWith(initialized: true, session: session, loading: false, clearError: true);
      await refreshAccount(syncSubscription: true, silent: false);
      return true;
    } catch (e) {
      state = state.copyWith(loading: false, error: _errorText(e));
      return false;
    }
  }

  Future<bool> register({
    required String email,
    required String password,
    String? inviteCode,
    String? emailCode,
  }) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final session = await _api.register(
        email: email,
        password: password,
        inviteCode: inviteCode,
        emailCode: emailCode,
      );
      await _saveSession(session);
      state = state.copyWith(initialized: true, session: session, loading: false, clearError: true);
      await refreshAccount(syncSubscription: true, silent: false);
      return true;
    } catch (e) {
      state = state.copyWith(loading: false, error: _errorText(e));
      return false;
    }
  }

  Future<bool> forgetPassword({
    required String email,
    required String password,
    required String emailCode,
  }) async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      await _api.forgetPassword(email: email, password: password, emailCode: emailCode);
      state = state.copyWith(loading: false, clearError: true);
      return true;
    } catch (e) {
      state = state.copyWith(loading: false, error: _errorText(e));
      return false;
    }
  }

  Future<bool> refreshAccount({bool syncSubscription = false, bool silent = false}) async {
    final session = state.session;
    if (session == null || session.authData.isEmpty) {
      return false;
    }
    state = state.copyWith(loading: true, clearError: true);
    try {
      final authData = session.authData;
      final userInfoFuture = _api.fetchUserInfo(authData);
      final subscribeFuture = _api.fetchSubscribe(authData);
      final noticesFuture = _api.fetchNotices(authData).catchError((Object _) => state.notices);
      final plansFuture = _api.fetchPlans(authData).catchError((Object _) => state.plans);

      final userInfo = await userInfoFuture;
      final subscribe = await subscribeFuture;
      final notices = await noticesFuture;
      final plans = await plansFuture;

      state = state.copyWith(
        loading: false,
        userInfo: userInfo,
        subscribe: subscribe,
        notices: notices,
        plans: plans,
        lastSyncedAt: DateTime.now(),
        clearError: true,
      );

      if (syncSubscription) {
        await syncCurrentSubscription(silent: silent);
      }
      return true;
    } on V2BoardApiException catch (e) {
      if (e.isUnauthorized) {
        await _handleExpiredSession(silent: silent);
        return false;
      }
      state = state.copyWith(loading: false, error: e.message);
      if (!silent) {
        _notify.showErrorToast(e.message);
      }
      return false;
    } catch (e) {
      final message = _errorText(e);
      state = state.copyWith(loading: false, error: message);
      if (!silent) {
        _notify.showErrorToast(message);
      }
      return false;
    }
  }

  Future<bool> syncCurrentSubscription({bool silent = false}) async {
    var subscribe = state.subscribe;
    final session = state.session;
    if (subscribe == null && session != null && session.authData.isNotEmpty) {
      try {
        subscribe = await _api.fetchSubscribe(session.authData);
        state = state.copyWith(subscribe: subscribe);
      } catch (e) {
        if (!silent) {
          _notify.showErrorToast(_errorText(e));
        }
        return false;
      }
    }
    final url = subscribe?.subscribeUrl.trim() ?? '';
    if (subscribe == null || url.isEmpty) {
      if (!silent) {
        _notify.showInfoToast('当前账号暂无可用订阅链接，请先购买套餐');
      }
      return false;
    }

    state = state.copyWith(syncingSubscription: true, clearError: true);
    try {
      final repo = await ref.read(profileRepositoryProvider.future);
      final label = subscribe.planName?.isNotEmpty == true
          ? '$yexingProfileLabel · ${subscribe.planName}'
          : yexingProfileLabel;

      final existingEither = await repo.watchAll().first;
      final existing = existingEither.getOrElse((_) => const []);
      for (final profile in existing) {
        final isSameUrl = profile is RemoteProfileEntity && profile.url.trim() == url;
        if (!isSameUrl) {
          await repo.deleteById(profile.id, profile.active).run();
        }
      }

      final result = await repo
          .upsertRemote(
            url,
            userOverride: UserOverride(name: label),
            activate: true,
          )
          .run();

      final synced = result.fold<bool>(
        (failure) {
          final msg = failure.toString();
          state = state.copyWith(syncingSubscription: false, error: msg);
          if (!silent) {
            _notify.showErrorToast('同步订阅失败：$msg');
          }
          return false;
        },
        (_) {
          state = state.copyWith(syncingSubscription: false, lastSyncedAt: DateTime.now());
          if (!silent) {
            _notify.showSuccessToast('夜行订阅已同步并激活');
          }
          return true;
        },
      );
      return synced;
    } catch (e) {
      final msg = _errorText(e);
      state = state.copyWith(syncingSubscription: false, error: msg);
      if (!silent) {
        _notify.showErrorToast('同步订阅失败：$msg');
      }
      return false;
    }
  }

  Future<bool> resetSubscriptionLink() async {
    final session = state.session;
    if (session == null || session.authData.isEmpty) {
      return false;
    }
    state = state.copyWith(loading: true, clearError: true);
    try {
      await _api.resetSubscriptionLink(session.authData);
      _notify.showInfoToast('订阅链接已重置，正在同步新配置…');
      return await refreshAccount(syncSubscription: true, silent: false);
    } on V2BoardApiException catch (e) {
      if (e.isUnauthorized) {
        await _handleExpiredSession(silent: false);
        return false;
      }
      state = state.copyWith(loading: false, error: e.message);
      _notify.showErrorToast(e.message);
      return false;
    } catch (e) {
      final msg = _errorText(e);
      state = state.copyWith(loading: false, error: msg);
      _notify.showErrorToast(msg);
      return false;
    }
  }

  Future<void> openQuickPurchase({int? planId}) async {
    final session = state.session;
    if (session == null || session.authData.isEmpty) {
      _notify.showInfoToast('请先登录夜行账号');
      return;
    }
    try {
      final redirect = planId != null ? 'plan/$planId' : 'plan';
      final url = await _api.getQuickLoginUrl(session.authData, redirect: redirect);
      final launched = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!launched) {
        _notify.showErrorToast('未能打开浏览器，请手动访问夜行官网');
      }
    } on V2BoardApiException catch (e) {
      if (e.isUnauthorized) {
        await _handleExpiredSession(silent: false);
        return;
      }
      _notify.showErrorToast(e.message);
    } catch (e) {
      _notify.showErrorToast(_errorText(e));
    }
  }

  Future<void> logout() async {
    await ref.read(connectionNotifierProvider.notifier).abortConnection();
    await _clearAllProfiles();
    await _saveSession(null);
    state = state.copyWith(
      loading: false,
      syncingSubscription: false,
      clearError: true,
      clearSession: true,
      clearAccountData: true,
    );
    _notify.showInfoToast('已退出夜行账号');
  }

  Future<void> _clearAllProfiles() async {
    try {
      final repo = await ref.read(profileRepositoryProvider.future);
      final existingEither = await repo.watchAll().first;
      final existing = existingEither.getOrElse((_) => const []);
      for (final profile in existing) {
        await repo.deleteById(profile.id, profile.active).run();
      }
    } catch (_) {}
  }

  Future<void> _handleExpiredSession({required bool silent}) async {
    await _saveSession(null);
    state = state.copyWith(
      loading: false,
      syncingSubscription: false,
      clearSession: true,
      clearAccountData: true,
      error: '登录状态已失效，请重新登录',
    );
    if (!silent) {
      _notify.showErrorToast('登录状态已失效，请重新登录');
    }
  }

  String _errorText(Object error) {
    if (error is V2BoardApiException) return error.message;
    return error.toString();
  }
}
