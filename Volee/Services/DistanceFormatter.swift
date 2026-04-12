//
//  DistanceFormatter.swift
//  Volee
//
//  Converts a raw distance in miles to a vague, privacy-friendly label.
//  < 1 mi     → "Less than 1 mi away"
//  1 – 4 mi   → "X mi away"  (nearest whole number)
//  5 – 9 mi   → "Under 10 mi away"
//  10 – 14 mi → "Under 15 mi away"
//  …and so on in 5-mile buckets.
//

import Foundation

func vagueDistance(_ miles: Double) -> String {
    guard miles >= 0 else { return "Nearby" }
    if miles < 1.0 {
        return "Less than 1 mi away"
    }
    if miles < 5.0 {
        let rounded = Int(miles.rounded())
        return "\(rounded) mi away"
    }
    // 5-mile buckets: 5→10, 10→15, 15→20, 20→25, 25→30, 30→35, 35→50, 50+
    let thresholds = [10, 15, 20, 25, 30, 35, 50]
    for t in thresholds {
        if miles < Double(t) {
            return "Under \(t) mi away"
        }
    }
    return "50+ mi away"
}
