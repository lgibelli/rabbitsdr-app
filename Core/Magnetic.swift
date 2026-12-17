import Foundation

/// Where a compass points. A compass, and a VOR beacon, count from magnetic north, which lies a few degrees away from true
/// north and wanders slowly. This is the World Magnetic Model 2025 of NOAA and the British Geological Survey, in the public
/// domain, for the years 2025 to 2030. After that it slowly gets worse, by about a tenth of a degree a year.
enum Magnetic {
    /// How many degrees magnetic north lies east of true north. `height` is above the Earth's ellipsoid, in km.
    static func declination(latitude: Double, longitude: Double, height: Double = 0, at date: Date = Date()) -> Double {
        declination(latitude: latitude, longitude: longitude, height: height, year: year(date))
    }

    static func declination(latitude: Double, longitude: Double, height: Double = 0, year: Double) -> Double {
        // From the ellipsoid of GPS to a sphere, where the model is written.
        let a = 6_378.137, f = 1 / 298.257223563, e2 = f * (2 - f), φ = latitude * .pi / 180, λ = longitude * .pi / 180
        let rc = a / (1 - e2 * sin(φ) * sin(φ)).squareRoot()
        let p = (rc + height) * cos(φ), z = (rc * (1 - e2) + height) * sin(φ)
        let r = (p * p + z * z).squareRoot(), φc = asin(z / r)
        let x = sin(φc), s = cos(φc)        // cosine and sine of the angle from the north pole

        // Schmidt's half-normalised Legendre functions and their slopes.
        var P = [[Double]](repeating: [Double](repeating: 0, count: 13), count: 13), dP = P
        P[0][0] = 1
        for n in 1...12 {
            for m in 0...n {
                if m == n {
                    let k = n == 1 ? 1 : (Double(2 * n - 1) / Double(2 * n)).squareRoot()
                    P[n][n] = k * s * P[n - 1][n - 1]; dP[n][n] = k * (s * dP[n - 1][n - 1] + x * P[n - 1][n - 1])
                } else {
                    let before = n - 2 >= m, k = before ? Double((n - 1) * (n - 1) - m * m).squareRoot() : 0, q = Double(n * n - m * m).squareRoot()
                    P[n][m] = (Double(2 * n - 1) * x * P[n - 1][m] - (before ? k * P[n - 2][m] : 0)) / q
                    dP[n][m] = (Double(2 * n - 1) * (x * dP[n - 1][m] - s * P[n - 1][m]) - (before ? k * dP[n - 2][m] : 0)) / q
                }
            }
        }
        // The field towards north, east and down, on the sphere.
        var north = 0.0, east = 0.0, down = 0.0
        let t = year - 2025
        for (n, m, g0, h0, gd, hd) in coefficients {
            let g = g0 + t * gd, h = h0 + t * hd, ar = pow(6_371.2 / r, Double(n + 2)), c = cos(Double(m) * λ), sn = sin(Double(m) * λ)
            north += ar * (g * c + h * sn) * dP[n][m]
            east += ar * Double(m) * (g * sn - h * c) * P[n][m] / s
            down -= ar * Double(n + 1) * (g * c + h * sn) * P[n][m]
        }
        // Back to the ellipsoid: only north turns.
        let ψ = φc - φ
        return atan2(east, north * cos(ψ) - down * sin(ψ)) * 180 / .pi
    }

    /// The date as a year with a fraction, as the model counts.
    static func year(_ date: Date) -> Double {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let y = c.component(.year, from: date), start = c.date(from: DateComponents(year: y))!, end = c.date(from: DateComponents(year: y + 1))!
        return Double(y) + date.timeIntervalSince(start) / end.timeIntervalSince(start)
    }

    /// n, m, g, h in nanotesla, and how much g and h change in a year. From WMM2025.COF of 13 November 2024.
    private static let coefficients: [(Int, Int, Double, Double, Double, Double)] = [
        (1, 0, -29351.8, 0.0, 12.0, 0.0),
        (1, 1, -1410.8, 4545.4, 9.7, -21.5),
        (2, 0, -2556.6, 0.0, -11.6, 0.0),
        (2, 1, 2951.1, -3133.6, -5.2, -27.7),
        (2, 2, 1649.3, -815.1, -8.0, -12.1),
        (3, 0, 1361.0, 0.0, -1.3, 0.0),
        (3, 1, -2404.1, -56.6, -4.2, 4.0),
        (3, 2, 1243.8, 237.5, 0.4, -0.3),
        (3, 3, 453.6, -549.5, -15.6, -4.1),
        (4, 0, 895.0, 0.0, -1.6, 0.0),
        (4, 1, 799.5, 278.6, -2.4, -1.1),
        (4, 2, 55.7, -133.9, -6.0, 4.1),
        (4, 3, -281.1, 212.0, 5.6, 1.6),
        (4, 4, 12.1, -375.6, -7.0, -4.4),
        (5, 0, -233.2, 0.0, 0.6, 0.0),
        (5, 1, 368.9, 45.4, 1.4, -0.5),
        (5, 2, 187.2, 220.2, 0.0, 2.2),
        (5, 3, -138.7, -122.9, 0.6, 0.4),
        (5, 4, -142.0, 43.0, 2.2, 1.7),
        (5, 5, 20.9, 106.1, 0.9, 1.9),
        (6, 0, 64.4, 0.0, -0.2, 0.0),
        (6, 1, 63.8, -18.4, -0.4, 0.3),
        (6, 2, 76.9, 16.8, 0.9, -1.6),
        (6, 3, -115.7, 48.8, 1.2, -0.4),
        (6, 4, -40.9, -59.8, -0.9, 0.9),
        (6, 5, 14.9, 10.9, 0.3, 0.7),
        (6, 6, -60.7, 72.7, 0.9, 0.9),
        (7, 0, 79.5, 0.0, -0.0, 0.0),
        (7, 1, -77.0, -48.9, -0.1, 0.6),
        (7, 2, -8.8, -14.4, -0.1, 0.5),
        (7, 3, 59.3, -1.0, 0.5, -0.8),
        (7, 4, 15.8, 23.4, -0.1, 0.0),
        (7, 5, 2.5, -7.4, -0.8, -1.0),
        (7, 6, -11.1, -25.1, -0.8, 0.6),
        (7, 7, 14.2, -2.3, 0.8, -0.2),
        (8, 0, 23.2, 0.0, -0.1, 0.0),
        (8, 1, 10.8, 7.1, 0.2, -0.2),
        (8, 2, -17.5, -12.6, 0.0, 0.5),
        (8, 3, 2.0, 11.4, 0.5, -0.4),
        (8, 4, -21.7, -9.7, -0.1, 0.4),
        (8, 5, 16.9, 12.7, 0.3, -0.5),
        (8, 6, 15.0, 0.7, 0.2, -0.6),
        (8, 7, -16.8, -5.2, -0.0, 0.3),
        (8, 8, 0.9, 3.9, 0.2, 0.2),
        (9, 0, 4.6, 0.0, -0.0, 0.0),
        (9, 1, 7.8, -24.8, -0.1, -0.3),
        (9, 2, 3.0, 12.2, 0.1, 0.3),
        (9, 3, -0.2, 8.3, 0.3, -0.3),
        (9, 4, -2.5, -3.3, -0.3, 0.3),
        (9, 5, -13.1, -5.2, 0.0, 0.2),
        (9, 6, 2.4, 7.2, 0.3, -0.1),
        (9, 7, 8.6, -0.6, -0.1, -0.2),
        (9, 8, -8.7, 0.8, 0.1, 0.4),
        (9, 9, -12.9, 10.0, -0.1, 0.1),
        (10, 0, -1.3, 0.0, 0.1, 0.0),
        (10, 1, -6.4, 3.3, 0.0, 0.0),
        (10, 2, 0.2, 0.0, 0.1, -0.0),
        (10, 3, 2.0, 2.4, 0.1, -0.2),
        (10, 4, -1.0, 5.3, -0.0, 0.1),
        (10, 5, -0.6, -9.1, -0.3, -0.1),
        (10, 6, -0.9, 0.4, 0.0, 0.1),
        (10, 7, 1.5, -4.2, -0.1, 0.0),
        (10, 8, 0.9, -3.8, -0.1, -0.1),
        (10, 9, -2.7, 0.9, -0.0, 0.2),
        (10, 10, -3.9, -9.1, -0.0, -0.0),
        (11, 0, 2.9, 0.0, 0.0, 0.0),
        (11, 1, -1.5, 0.0, -0.0, -0.0),
        (11, 2, -2.5, 2.9, 0.0, 0.1),
        (11, 3, 2.4, -0.6, 0.0, -0.0),
        (11, 4, -0.6, 0.2, 0.0, 0.1),
        (11, 5, -0.1, 0.5, -0.1, -0.0),
        (11, 6, -0.6, -0.3, 0.0, -0.0),
        (11, 7, -0.1, -1.2, -0.0, 0.1),
        (11, 8, 1.1, -1.7, -0.1, -0.0),
        (11, 9, -1.0, -2.9, -0.1, 0.0),
        (11, 10, -0.2, -1.8, -0.1, 0.0),
        (11, 11, 2.6, -2.3, -0.1, 0.0),
        (12, 0, -2.0, 0.0, 0.0, 0.0),
        (12, 1, -0.2, -1.3, 0.0, -0.0),
        (12, 2, 0.3, 0.7, -0.0, 0.0),
        (12, 3, 1.2, 1.0, -0.0, -0.1),
        (12, 4, -1.3, -1.4, -0.0, 0.1),
        (12, 5, 0.6, -0.0, -0.0, -0.0),
        (12, 6, 0.6, 0.6, 0.1, -0.0),
        (12, 7, 0.5, -0.1, -0.0, -0.0),
        (12, 8, -0.1, 0.8, 0.0, 0.0),
        (12, 9, -0.4, 0.1, 0.0, -0.0),
        (12, 10, -0.2, -1.0, -0.1, -0.0),
        (12, 11, -1.3, 0.1, -0.0, 0.0),
        (12, 12, -0.7, 0.2, -0.1, -0.1)
    ]
}

extension Globe {
    /// The place `km` away towards `degrees` from true north, along the shortest way over the Earth.
    func going(_ degrees: Double, km: Double) -> Globe {
        let r = Double.pi / 180, d = km / 6_371, b = degrees * r, a = latitude * r, l = longitude * r
        let to = asin(sin(a) * cos(d) + cos(a) * sin(d) * cos(b))
        let lon = l + atan2(sin(b) * sin(d) * cos(a), cos(d) - sin(a) * sin(to))
        return Globe(latitude: to / r, longitude: remainder(lon / r, 360))
    }
}
