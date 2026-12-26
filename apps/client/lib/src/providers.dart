import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:professor_authentication/professor_authentication.dart';
import 'package:professor_core/professor_core.dart';
import 'package:professor_database/professor_database.dart';
import 'package:professor_synchronization/professor_synchronization.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'gateways/supabase_sync_gateway.dart';
import 'repository.dart';
import 'sync/sync_controller.dart';

/// Build-time Supabase configuration (`--dart-define=...`).
final supabaseConfigProvider = Provider<SupabaseConfig>((ref) => SupabaseConfig.fromEnvironment);

final supabaseClientProvider = Provider<SupabaseClient>((ref) => Supabase.instance.client);

final secureStoreProvider = Provider<SecureKvStore>((ref) => FlutterSecureKvStore());

final authServiceProvider = Provider<AuthService>((ref) {
  final client = ref.watch(supabaseClientProvider);
  return AuthService(gateway: SupabaseAuthGateway(client), store: ref.watch(secureStoreProvider));
});

final profileServiceProvider = Provider<ProfileService>((ref) => ProfileService(ref.watch(supabaseClientProvider)));

final tenantServiceProvider = Provider<TenantService>((ref) => TenantService(ref.watch(supabaseClientProvider)));

/// Stable per-install device identifier. Overridden in `main.dart` after it is
/// read from (or written to) secure storage.
final deviceIdProvider = Provider<String>((ref) => 'local-device');

final databaseProvider = Provider<AppDatabase>((ref) => openAppDatabase(name: 'professor_local'));

final outboxStoreProvider = Provider<OutboxStore>((ref) => DriftOutboxStore(ref.watch(databaseProvider)));

final cursorStoreProvider = Provider<PullCursorStore>((ref) => DriftPullCursorStore(ref.watch(databaseProvider)));

final syncGatewayProvider = Provider<SyncGateway>((ref) => SupabaseSyncGateway(ref.watch(supabaseClientProvider)));

final syncMirrorProvider = Provider<DriftServerMirror>((ref) => DriftServerMirror(ref.watch(databaseProvider)));

/// Tenant-scoped offline sync controller. Each tenant gets its own engine so
/// queued operations are pushed against the matching tenant id.
final syncControllerProvider = Provider.family<SyncController, String>((ref, tenantId) {
  final deviceId = ref.watch(deviceIdProvider);
  final gateway = ref.watch(syncGatewayProvider);
  final engine = SyncEngine(
    store: ref.watch(outboxStoreProvider),
    gateway: gateway,
    tenantId: tenantId,
    deviceId: deviceId,
  );
  final puller = SyncPuller(
    gateway: gateway,
    tenantId: tenantId,
    deviceId: deviceId,
    cursorStore: ref.watch(cursorStoreProvider),
  );
  return SyncController(engine: engine, puller: puller, mirror: ref.watch(syncMirrorProvider));
});

final clientRepositoryProvider = Provider.family<ClientRepository, String>(
  (ref, tenantId) => ClientRepository(ref.watch(supabaseClientProvider), tenantId),
);

/// Bumped after any mutation so tenant-scoped read providers refresh.
final dataRevisionProvider = StateProvider<int>((ref) => 0);

void markTenantDataChanged(WidgetRef ref) => ref.read(dataRevisionProvider.notifier).state++;

// ---------------------------------------------------------------------------
// UI preferences (language + theme) persisted in secure storage
// ---------------------------------------------------------------------------
class UiPrefs {
  const UiPrefs({this.language = 'ar', this.themeMode = ThemeMode.system});

  final String language;
  final ThemeMode themeMode;

  UiPrefs copyWith({String? language, ThemeMode? themeMode}) =>
      UiPrefs(language: language ?? this.language, themeMode: themeMode ?? this.themeMode);
}

class UiPrefsNotifier extends StateNotifier<UiPrefs> {
  UiPrefsNotifier(this._store) : super(const UiPrefs()) {
    _load();
  }

  final SecureKvStore _store;

  static const String languageKey = 'client.locale';
  static const String themeKey = 'client.theme';

  Future<void> _load() async {
    try {
      final language = await _store.read(languageKey);
      final theme = await _store.read(themeKey);
      if (!mounted) return;
      state = UiPrefs(
        language: language == 'en' || language == 'ar' ? language! : state.language,
        themeMode: _parseTheme(theme) ?? state.themeMode,
      );
    } catch (_) {
      // Preference storage is best-effort; defaults remain in effect.
    }
  }

  static ThemeMode? _parseTheme(String? raw) {
    switch (raw) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      case 'system':
        return ThemeMode.system;
      default:
        return null;
    }
  }

  static String _themeName(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }

  Future<void> setLanguage(String language) async {
    if (language != 'en' && language != 'ar') return;
    state = state.copyWith(language: language);
    try {
      await _store.write(languageKey, language);
    } catch (_) {}
  }

  Future<void> toggleLanguage() => setLanguage(state.language == 'ar' ? 'en' : 'ar');

  Future<void> setThemeMode(ThemeMode mode) async {
    state = state.copyWith(themeMode: mode);
    try {
      await _store.write(themeKey, _themeName(mode));
    } catch (_) {}
  }

  Future<void> toggleTheme(Brightness currentBrightness) =>
      setThemeMode(currentBrightness == Brightness.dark ? ThemeMode.light : ThemeMode.dark);
}

final uiPrefsProvider = StateNotifierProvider<UiPrefsNotifier, UiPrefs>((ref) => UiPrefsNotifier(ref.watch(secureStoreProvider)));

// ---------------------------------------------------------------------------
// Client session + tenant context
// ---------------------------------------------------------------------------
enum ClientStage { loading, signedOut, chooseTenant, ready }

class ClientSessionState {
  const ClientSessionState({
    this.stage = ClientStage.loading,
    this.user,
    this.memberships = const [],
    this.invitations = const [],
    this.tenant,
    this.entitlements = const {},
    this.error,
    this.busy = false,
  });

  final ClientStage stage;
  final AppUser? user;
  final List<TenantMembership> memberships;
  final List<TenantMembership> invitations;
  final TenantMembership? tenant;
  final Map<String, dynamic> entitlements;
  final String? error;
  final bool busy;

  bool get isReady => stage == ClientStage.ready && tenant != null;

  String get tenantId => tenant?.tenantId ?? '';

  Currency get currency => Currency.byCode(tenant?.baseCurrency ?? 'YER');

  String get accessMode => (entitlements['access_mode'] ?? 'full').toString();

  bool get canWrite => accessMode == 'full';

  List<String> get permissions {
    final raw = entitlements['permissions'];
    if (raw is List) return raw.map((entry) => entry.toString()).toList(growable: false);
    return const [];
  }

  bool hasPermission(String permission) =>
      permissions.isEmpty || permissions.contains('*') || permissions.contains(permission);

  ClientSessionState copyWith({
    ClientStage? stage,
    AppUser? user,
    List<TenantMembership>? memberships,
    List<TenantMembership>? invitations,
    TenantMembership? tenant,
    bool clearTenant = false,
    Map<String, dynamic>? entitlements,
    String? error,
    bool clearError = false,
    bool? busy,
  }) =>
      ClientSessionState(
        stage: stage ?? this.stage,
        user: user ?? this.user,
        memberships: memberships ?? this.memberships,
        invitations: invitations ?? this.invitations,
        tenant: clearTenant ? null : (tenant ?? this.tenant),
        entitlements: entitlements ?? this.entitlements,
        error: clearError ? null : (error ?? this.error),
        busy: busy ?? this.busy,
      );
}

class ClientSessionNotifier extends StateNotifier<ClientSessionState> {
  ClientSessionNotifier(this._ref) : super(const ClientSessionState()) {
    init();
  }

  final Ref _ref;

  Future<void> init() async {
    try {
      final user = _ref.read(authServiceProvider).currentUser;
      if (user == null) {
        if (mounted) state = const ClientSessionState(stage: ClientStage.signedOut);
        return;
      }
      await _loadContext();
    } catch (error) {
      if (!mounted) return;
      state = ClientSessionState(stage: ClientStage.signedOut, error: ErrorMapper.map(error).message);
    }
  }

  Future<void> _loadContext({String? preferTenantId}) async {
    final auth = _ref.read(authServiceProvider);
    final tenantService = _ref.read(tenantServiceProvider);
    if (auth.currentUser == null) {
      if (mounted) state = const ClientSessionState(stage: ClientStage.signedOut);
      return;
    }
    if (mounted) {
      state = state.copyWith(stage: ClientStage.loading, busy: true, clearError: true);
    }
    try {
      final memberships = await tenantService.listMyMemberships();
      List<TenantMembership> invitations = const [];
      try {
        invitations = await tenantService.listPendingInvitations();
      } catch (_) {
        // Invitations are optional; membership discovery is the critical path.
      }
      AppUser? user;
      try {
        user = await _ref.read(profileServiceProvider).loadCurrentUser();
      } catch (_) {
        user = auth.currentUser;
      }
      if (!mounted) return;

      final active = memberships.where((m) => m.isActive).toList(growable: false);
      final preferred = preferTenantId ?? await auth.selectedTenantId();
      TenantMembership? selected;
      if (preferred != null) {
        for (final membership in active) {
          if (membership.tenantId == preferred) {
            selected = membership;
            break;
          }
        }
      }
      if (selected == null && active.length == 1) {
        selected = active.single;
        await auth.selectTenant(selected.tenantId);
      }
      if (selected == null) {
        state = ClientSessionState(
          stage: ClientStage.chooseTenant,
          user: user,
          memberships: active,
          invitations: invitations,
        );
        return;
      }
      await _activate(
        selected,
        user: user,
        memberships: active,
        invitations: invitations,
      );
    } catch (error) {
      if (!mounted) return;
      final message = ErrorMapper.map(error).message;
      if (auth.currentUser == null) {
        state = ClientSessionState(stage: ClientStage.signedOut, error: message);
      } else {
        state = state.copyWith(stage: ClientStage.chooseTenant, busy: false, error: message);
      }
    }
  }

  Future<void> _activate(
    TenantMembership membership, {
    AppUser? user,
    List<TenantMembership>? memberships,
    List<TenantMembership>? invitations,
  }) async {
    state = state.copyWith(busy: true, clearError: true);
    Map<String, dynamic> entitlements = const {};
    String? warning;
    try {
      entitlements = await _ref.read(tenantServiceProvider).myEntitlements(membership.tenantId);
    } catch (error) {
      warning = ErrorMapper.map(error).message;
    }
    if (!mounted) return;
    state = ClientSessionState(
      stage: ClientStage.ready,
      user: user ?? state.user,
      memberships: memberships ?? state.memberships,
      invitations: invitations ?? state.invitations,
      tenant: membership,
      entitlements: entitlements,
      error: warning,
    );
  }

  Future<AuthSignUpResult?> signUp({
    required String email,
    required String password,
    String? fullName,
  }) async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      final auth = _ref.read(authServiceProvider);
      final result = await auth.signUp(email: email, password: password, fullName: fullName);
      if (!mounted) return result;
      if (result.requiresEmailConfirmation || auth.currentUser == null) {
        state = const ClientSessionState(stage: ClientStage.signedOut);
      } else {
        await _loadContext();
      }
      return result;
    } catch (error) {
      if (!mounted) return null;
      state = ClientSessionState(stage: ClientStage.signedOut, error: ErrorMapper.map(error).message);
      return null;
    }
  }

  Future<void> signIn({required String email, required String password}) async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      await _ref.read(authServiceProvider).signIn(email: email, password: password);
      if (!mounted) return;
      await _loadContext();
    } catch (error) {
      if (!mounted) return;
      state = ClientSessionState(stage: ClientStage.signedOut, error: ErrorMapper.map(error).message);
    }
  }

  Future<void> selectTenant(TenantMembership membership) async {
    if (state.busy) return;
    await _ref.read(authServiceProvider).selectTenant(membership.tenantId);
    try {
      await _ref.read(databaseProvider).clearTenantMirror();
    } catch (_) {
      // Local mirror is a cache; failure must not block switching businesses.
    }
    await _activate(membership);
  }

  Future<void> showTenantChooser() async {
    await _ref.read(authServiceProvider).clearSelectedTenant();
    if (!mounted) return;
    state = state.copyWith(stage: ClientStage.chooseTenant, clearTenant: true, clearError: true, busy: false);
  }

  Future<RegisteredTenant?> registerTenant({
    required String businessName,
    String countryCode = 'YE',
    String baseCurrency = 'YER',
    String timezone = 'Asia/Aden',
  }) async {
    if (state.busy) return null;
    state = state.copyWith(busy: true, clearError: true);
    try {
      final created = await _ref.read(tenantServiceProvider).registerTenant(
            businessName: businessName,
            countryCode: countryCode,
            baseCurrency: baseCurrency,
            timezone: timezone,
          );
      if (!mounted) return created;
      await _loadContext(preferTenantId: created.tenantId);
      return created;
    } catch (error) {
      if (!mounted) return null;
      state = state.copyWith(busy: false, error: ErrorMapper.map(error).message);
      return null;
    }
  }

  Future<bool> acceptInvitation(String memberId) async {
    if (state.busy) return false;
    state = state.copyWith(busy: true, clearError: true);
    try {
      final tenantId = await _ref.read(tenantServiceProvider).acceptInvitation(memberId);
      if (!mounted) return true;
      await _loadContext(preferTenantId: tenantId);
      return true;
    } catch (error) {
      if (!mounted) return false;
      state = state.copyWith(busy: false, error: ErrorMapper.map(error).message);
      return false;
    }
  }

  Future<void> refresh() async {
    if (_ref.read(authServiceProvider).currentUser == null) {
      if (mounted) state = const ClientSessionState(stage: ClientStage.signedOut);
      return;
    }
    await _loadContext(preferTenantId: state.tenant?.tenantId);
  }

  Future<void> signOut() async {
    state = state.copyWith(busy: true, clearError: true);
    try {
      await _ref.read(authServiceProvider).signOut();
    } catch (_) {
      // Local session is cleared even if the network call fails.
    }
    try {
      await _ref.read(databaseProvider).clearTenantMirror();
    } catch (_) {}
    if (!mounted) return;
    state = const ClientSessionState(stage: ClientStage.signedOut);
  }
}

final clientSessionProvider = StateNotifierProvider<ClientSessionNotifier, ClientSessionState>(
  (ref) => ClientSessionNotifier(ref),
);

String failureText(Object error) => ErrorMapper.map(error).message;

// ---------------------------------------------------------------------------
// Tenant-scoped read providers
// ---------------------------------------------------------------------------
final productsProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).products();
});

final warehousesProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).warehouses();
});

final customersProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).customers();
});

final suppliersProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).suppliers();
});

final accountsProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).chartOfAccounts();
});

final salesInvoicesProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).salesInvoices();
});

final purchaseInvoicesProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).purchaseInvoices();
});

final journalEntriesProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).journalEntries();
});

final expensesProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).expenses();
});

final inventoryMovementsProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).inventoryMovements();
});

final stockProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).stock();
});

final tenantProfileProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).tenantProfile();
});

typedef DateRangeQuery = ({String tenantId, DateTime from, DateTime to});

final dashboardProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, DateRangeQuery>((ref, query) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(query.tenantId)).dashboard(from: query.from, to: query.to);
});

typedef PeriodQuery = ({String tenantId, DateTime? from, DateTime? to});

final trialBalanceProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, PeriodQuery>((ref, query) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(query.tenantId)).trialBalance(from: query.from, to: query.to);
});

final profitLossProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, DateRangeQuery>((ref, query) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(query.tenantId)).profitAndLoss(from: query.from, to: query.to);
});

final balanceSheetProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, ({String tenantId, DateTime asOf})>((ref, query) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(query.tenantId)).balanceSheet(asOf: query.asOf);
});

typedef LedgerQuery = ({String tenantId, String accountId, DateTime? from, DateTime? to});

final generalLedgerProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, LedgerQuery>((ref, query) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(query.tenantId)).generalLedger(
        accountId: query.accountId,
        from: query.from,
        to: query.to,
      );
});

final accountTransfersProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).accountTransfers();
});

final accountingPeriodsProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>((ref, tenantId) {
  ref.watch(dataRevisionProvider);
  return ref.watch(clientRepositoryProvider(tenantId)).accountingPeriods();
});

typedef JournalLinesQuery = ({String tenantId, String entryId});

final journalLinesProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, JournalLinesQuery>((ref, query) {
  return ref.watch(clientRepositoryProvider(query.tenantId)).journalLines(query.entryId);
});

typedef PartyStatementQuery = ({String tenantId, String partyType, String partyId, DateTime? from, DateTime? to});

final partyStatementProvider = FutureProvider.autoDispose.family<Map<String, dynamic>, PartyStatementQuery>((ref, query) {
  return ref.watch(clientRepositoryProvider(query.tenantId)).partyStatement(
        partyType: query.partyType,
        partyId: query.partyId,
        from: query.from,
        to: query.to,
      );
});

// ---------------------------------------------------------------------------
// Sync helpers
// ---------------------------------------------------------------------------
final outboxProvider = StreamProvider.autoDispose<List<SyncOperation>>((ref) => ref.watch(outboxStoreProvider).watchAll());

/// Queues an operation and attempts to push immediately. Returns true when the
/// server accepted every queued operation; false means it remains queued for
/// the Sync Center / next connection.
Future<bool> enqueueAndSync(
  WidgetRef ref, {
  required String tenantId,
  required String operationType,
  required Map<String, dynamic> payload,
  String? idempotencyKey,
}) async {
  final controller = ref.read(syncControllerProvider(tenantId));
  await controller.engine.enqueue(
    operationType: operationType,
    payload: payload,
    idempotencyKey: idempotencyKey,
  );
  var synced = false;
  try {
    final report = await controller.pushPending();
    synced = report.isClean;
  } catch (_) {
    synced = false;
  }
  markTenantDataChanged(ref);
  return synced;
}
