import CoreLocation
import Flutter
import HealthKit
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  private let healthRoutes = HealthRouteChannel()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets run reminders show while the app is open.
    UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    GeneratedPluginRegistrant.register(with: self)
    if let registrar = self.registrar(forPlugin: "EnduraHealthRoutes") {
      healthRoutes.register(with: registrar.messenger())
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

/// Reads the GPS route of an HKWorkout written by another app (Apple Watch
/// Workout app, Garmin Connect ...). The `health` plugin lists workouts but
/// can't read their routes. Mirrors the Android HealthRouteChannel contract:
/// every call degrades to "no route" instead of erroring to Dart.
final class HealthRouteChannel {
  static let channelName = "endura/health_routes"

  private let store = HKHealthStore()

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "requestRouteAccess":
        self.requestRouteAccess(result)
      case "readSession":
        let args = call.arguments as? [String: Any]
        self.readSession(id: args?["id"] as? String, result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// HealthKit never reveals whether read access was granted, so this only
  /// reports that the prompt ran.
  private func requestRouteAccess(_ result: @escaping FlutterResult) {
    guard HKHealthStore.isHealthDataAvailable() else {
      result(false)
      return
    }
    let types: Set<HKObjectType> = [HKSeriesType.workoutRoute(), HKObjectType.workoutType()]
    store.requestAuthorization(toShare: nil, read: types) { success, _ in
      DispatchQueue.main.async { result(success) }
    }
  }

  private func readSession(id: String?, _ result: @escaping FlutterResult) {
    guard HKHealthStore.isHealthDataAvailable(),
          let id = id, let uuid = UUID(uuidString: id) else {
      result(["routeStatus": "unavailable"])
      return
    }
    let workoutQuery = HKSampleQuery(
      sampleType: HKObjectType.workoutType(),
      predicate: HKQuery.predicateForObject(with: uuid),
      limit: 1,
      sortDescriptors: nil
    ) { [weak self] _, samples, _ in
      guard let self = self, let workout = samples?.first as? HKWorkout else {
        DispatchQueue.main.async { result(["routeStatus": "unavailable"]) }
        return
      }
      self.readRoute(of: workout) { locations in
        let distance = workout.totalDistance?.doubleValue(for: HKUnit.meter())
        let points: [[String: Any]] = locations.map { loc in
          var p: [String: Any] = [
            "t": Int(loc.timestamp.timeIntervalSince1970 * 1000),
            "lat": loc.coordinate.latitude,
            "lng": loc.coordinate.longitude,
          ]
          if loc.verticalAccuracy >= 0 { p["alt"] = loc.altitude }
          return p
        }
        var payload: [String: Any] = [
          "routeStatus": points.isEmpty ? "none" : "data",
          "route": points,
        ]
        if let distance = distance { payload["distanceM"] = distance }
        DispatchQueue.main.async { result(payload) }
      }
    }
    store.execute(workoutQuery)
  }

  /// All locations of every route attached to [workout], in time order.
  private func readRoute(of workout: HKWorkout, completion: @escaping ([CLLocation]) -> Void) {
    let routeQuery = HKSampleQuery(
      sampleType: HKSeriesType.workoutRoute(),
      predicate: HKQuery.predicateForObjects(from: workout),
      limit: HKObjectQueryNoLimit,
      sortDescriptors: nil
    ) { [weak self] _, samples, _ in
      guard let self = self,
            let routes = samples as? [HKWorkoutRoute], !routes.isEmpty else {
        completion([])
        return
      }
      var collected: [CLLocation] = []
      let lock = NSLock()
      let group = DispatchGroup()
      for route in routes {
        group.enter()
        var finished = false
        let query = HKWorkoutRouteQuery(route: route) { _, locations, done, error in
          lock.lock()
          if let locations = locations { collected.append(contentsOf: locations) }
          let shouldLeave = (done || error != nil) && !finished
          if shouldLeave { finished = true }
          lock.unlock()
          if shouldLeave { group.leave() }
        }
        self.store.execute(query)
      }
      group.notify(queue: .global()) {
        completion(collected.sorted { $0.timestamp < $1.timestamp })
      }
    }
    store.execute(routeQuery)
  }
}
