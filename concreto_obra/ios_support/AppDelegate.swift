import CoreLocation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let location = WorkLocation()

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "concreto_obra/device",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "location":
        self?.location.request(result)
      case "loadEstimates":
        result(UserDefaults.standard.string(forKey: "manualEstimates"))
      case "saveEstimates":
        UserDefaults.standard.set(call.arguments as? String, forKey: "manualEstimates")
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

private final class WorkLocation: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var pending: FlutterResult?
  private var timeout: DispatchWorkItem?
  private var locating = false
  private var authorizationStatus: CLAuthorizationStatus {
    if #available(iOS 14.0, *) {
      return manager.authorizationStatus
    }
    return CLLocationManager.authorizationStatus()
  }

  override init() {
    super.init()
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    manager.delegate = self
  }

  func request(_ result: @escaping FlutterResult) {
    guard pending == nil else {
      result(FlutterError(code: "busy", message: nil, details: nil))
      return
    }
    pending = result
    // The system-wide setting check can block, so keep it off the UI thread.
    DispatchQueue.global().async { [weak self] in
      let enabled = CLLocationManager.locationServicesEnabled()
      DispatchQueue.main.async {
        guard let self, self.pending != nil else { return }
        if !enabled {
          self.finish(error: "disabled")
        } else if self.authorizationStatus == .notDetermined {
          self.manager.requestWhenInUseAuthorization()
        } else {
          self.handleAuthorization()
        }
      }
    }
  }

  private func handleAuthorization() {
    guard pending != nil else { return }
    switch authorizationStatus {
    case .authorizedWhenInUse, .authorizedAlways:
      guard !locating else { return }
      locating = true
      let limit = DispatchWorkItem { [weak self] in self?.finish(error: "timeout") }
      timeout = limit
      DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: limit)
      manager.startUpdatingLocation()
    case .denied, .restricted:
      finish(error: "denied")
    case .notDetermined:
      break
    @unknown default:
      finish(error: "unavailable")
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    handleAuthorization()
  }

  func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
    if #available(iOS 14.0, *) { return }
    handleAuthorization()
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let fix = locations.last, fix.horizontalAccuracy >= 0,
          abs(fix.timestamp.timeIntervalSinceNow) <= 30 else { return }
    finish(value: ["latitude": fix.coordinate.latitude, "longitude": fix.coordinate.longitude])
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    if (error as? CLError)?.code == .locationUnknown { return }
    if (error as? CLError)?.code == .denied {
      DispatchQueue.global().async { [weak self] in
        let enabled = CLLocationManager.locationServicesEnabled()
        DispatchQueue.main.async { self?.finish(error: enabled ? "denied" : "disabled") }
      }
    } else {
      finish(error: "unavailable")
    }
  }

  private func finish(value: [String: Double]? = nil, error: String? = nil) {
    guard let result = pending else { return }
    pending = nil
    locating = false
    timeout?.cancel()
    manager.stopUpdatingLocation()
    if let error {
      result(FlutterError(code: error, message: nil, details: nil))
    } else {
      result(value)
    }
  }
}
