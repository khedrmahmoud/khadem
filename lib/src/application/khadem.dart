import 'package:khadem/container.dart';
import 'package:khadem/contracts.dart';
import 'package:khadem/service_provider.dart';

import '../../logging.dart';
import '../core/database/index.dart';
import '../core/http/index.dart';
import '../core/queue/index.dart';
import '../core/scheduler/index.dart';
import '../core/socket/index.dart';
import '../core/storage/index.dart';
import '../core/view/index.dart';
import '../support/index.dart';

/// Central access point for all Khadem framework services and utilities.
class Khadem {
  Khadem._();

  // ========= 🔧 Container & Provider System =========

  static ContainerInterface? _customContainer;

  /// Returns the current IoC container (default or custom).
  static ContainerInterface get container =>
      _customContainer ?? ContainerProvider.instance;

  /// Resolves a service from the container.
  static T make<T>([String? context]) => container.resolve<T>(context);

  /// Returns the service provider manager.
  static final ServiceProviderManager _providerManager = ServiceProviderManager(
    container,
  );

  static ServiceProviderManager get providers => _providerManager;

  // ========= ⚙️ Core Bootstrapping =========

  /// Registers application service providers.
  static Future<void> registerApplicationServices(
    List<ServiceProvider> serviceProviders,
  ) async {
    register(serviceProviders);
  }

  /// Lightweight boot (ideal for master isolate).
  static Future<void> boot() async {
    await providers.bootAll();
  }

  /// Register service providers.
  static void register(List<ServiceProvider> serviceProviders) {
    providers.registerAll(serviceProviders);
  }

  /// Inject external container (useful for testing).
  static Future<ContainerInterface> use(ContainerInterface container) async {
    _customContainer = container;
    return _customContainer!;
  }

  /// Register configurations from a registry map.
  static void loadConfigs(Map<String, Map<String, dynamic>> configs) {
    config.loadFromRegistry(configs);
  }

  // ========= 🧠 Common Services =========

  static Logger get logger => container.resolve<Logger>();
  static ICacheManager get cache => container.resolve<ICacheManager>();
  static EnvInterface get env => container.resolve<EnvInterface>();
  static ConfigInterface get config => container.resolve<ConfigInterface>();

  static MiddlewarePipeline get middleware =>
      container.resolve<MiddlewarePipeline>();
  static DatabaseManager get db => container.resolve<DatabaseManager>();
  static Migrator get migrator => container.resolve<Migrator>();
  static SeederManager get seeder => container.resolve<SeederManager>();
  static QueueManager get queue => container.resolve<QueueManager>();
  // ignore: deprecated_member_use_from_same_package
  static EventSystemInterface get eventBus =>
      // ignore: deprecated_member_use_from_same_package
      container.resolve<EventSystemInterface>();

  /// Returns the event dispatcher.
  static Dispatcher get events => container.resolve<Dispatcher>();

  static SocketManager get socket => container.resolve<SocketManager>();
  static StorageManager get storage => container.resolve<StorageManager>();

  // URL and Asset Services
  static UrlService get urlService => container.resolve<UrlService>();
  static AssetService get assetService => container.resolve<AssetService>();

  // ========= 📅 Scheduler & View System =========

  /// Returns the scheduler engine for managing tasks.
  static SchedulerEngine get scheduler => SchedulerEngine();

  /// Returns the view renderer for template rendering.
  static ViewRenderer get view => ViewRenderer.instance;

  // ========= 🛠️ Miscellaneous Helpers & Utilities ========

  /// Framework version.
  static String get version => KhademPackageMetadataLoader.loadSync().version;

  /// Checks if the framework is fully booted.
  static bool get isBooted => providers.isBooted;

  /// Checks if the application is running in production mode.
  static bool get isProduction =>
      env.getOrDefault('APP_ENV', 'production') == 'production';

  /// Checks if the application is running in development mode.
  static bool get isDevelopment =>
      env.getOrDefault('APP_ENV', 'production') == 'development';

  /// Validates fail-closed security invariants when running in production.
  ///
  /// Throws [ConfigException] if critical misconfigurations (such as an
  /// empty/weak `JWT_SECRET` or `APP_DEBUG=true`) are detected in production.
  static void verifyProductionSecurity() {
    SecurityAuditService.assertProductionSafe(env);
  }

  /// Shuts down all services (e.g., stops schedulers, closes DB connections).
  static Future<void> shutdown() async {
    scheduler.stopAll();
    await db.close();
    // Add more cleanup as needed
  }
}
