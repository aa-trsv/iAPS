import Foundation
import LibreTransmitter
import Swinject

struct Calibration: JSON, Hashable, Identifiable {
    let x: Double
    let y: Double
    var ottaiSensorID: String?
    var date = Date()

    static let zero = Calibration(x: 0, y: 0)

    var id = UUID()
}

protocol CalibrationService {
    var slope: Double { get }
    var intercept: Double { get }
    var calibrations: [Calibration] { get }

    func selectSensor(ottaiSensorID: String?)
    func addCalibration(_ calibration: Calibration)
    func removeCalibration(_ calibration: Calibration)
    func removeAllCalibrations()
    func removeLast()

    func calibrate(value: Double) -> Double
    func calibrate(value: Double, ottaiSensorID: String?) -> Double
}

final class BaseCalibrationService: CalibrationService, Injectable {
    private enum Config {
        static let minSlope = 0.8
        static let maxSlope = 1.25
        static let minIntercept = -100.0
        static let maxIntercept = 100.0
        static let maxValue = 500.0
        static let minValue = 0.0
    }

    @Injected() var storage: FileStorage!
    @Injected() var notificationCenter: NotificationCenter!
    private var lifetime = Lifetime()

    private let calibrationFile: String
    private let lock = NSLock()
    private var selectedOttaiSensorID: String?
    var calibrations: [Calibration] { lock.withLock { points } }

    private var points: [Calibration] = [] {
        didSet {
            storage.save(points, as: calibrationFile)
        }
    }

    init(resolver: Resolver, calibrationFile: String = OpenAPS.FreeAPS.calibrations) {
        self.calibrationFile = calibrationFile
        injectServices(resolver)
        points = storage.retrieve(calibrationFile, as: [Calibration].self) ?? []
        subscribe()
    }

    private func subscribe() {
        notificationCenter.publisher(for: .newSensorDetected)
            .sink { [weak self] _ in
                self?.removeAllCalibrations()
            }
            .store(in: &lifetime)
    }

    var slope: Double { lock.withLock { calculateSlope() } }

    private func calculateSlope() -> Double {
        guard points.count >= 2 else {
            return 1
        }

        let xs = points.map(\.x)
        let ys = points.map(\.y)
        let sum1 = average(multiply(xs, ys)) - average(xs) * average(ys)
        let sum2 = average(multiply(xs, xs)) - pow(average(xs), 2)
        guard sum2 > 0 else { return 1 }
        let slope = sum1 / sum2

        return min(max(slope, Config.minSlope), Config.maxSlope)
    }

    var intercept: Double { lock.withLock { calculateIntercept() } }

    private func calculateIntercept() -> Double {
        guard points.count >= 1 else {
            return 0
        }
        let xs = points.map(\.x)
        let ys = points.map(\.y)

        let intercept = average(ys) - calculateSlope() * average(xs)

        return min(max(intercept, Config.minIntercept), Config.maxIntercept)
    }

    func calibrate(value: Double) -> Double {
        lock.withLock { linearRegression(value) }
    }

    func calibrate(value: Double, ottaiSensorID: String?) -> Double {
        lock.withLock {
            guard selectedOttaiSensorID == ottaiSensorID, !points.isEmpty else { return value }
            return linearRegression(value)
        }
    }

    func selectSensor(ottaiSensorID: String?) {
        lock.withLock {
            selectedOttaiSensorID = ottaiSensorID
            if points.contains(where: { $0.ottaiSensorID != ottaiSensorID }) {
                points.removeAll()
            }
        }
    }

    func addCalibration(_ calibration: Calibration) {
        lock.withLock {
            guard calibration.ottaiSensorID == selectedOttaiSensorID else { return }
            points.append(calibration)
        }
    }

    func removeCalibration(_ calibration: Calibration) {
        lock.withLock { points.removeAll { $0 == calibration } }
    }

    func removeAllCalibrations() {
        lock.withLock { points.removeAll() }
    }

    func removeLast() {
        lock.withLock { _ = points.popLast() }
    }

    private func average(_ input: [Double]) -> Double {
        input.reduce(0, +) / Double(input.count)
    }

    private func multiply(_ a: [Double], _ b: [Double]) -> [Double] {
        zip(a, b).map(*)
    }

    private func linearRegression(_ x: Double) -> Double {
        (calculateIntercept() + calculateSlope() * x).clamped(Config.minValue ... Config.maxValue)
    }
}
