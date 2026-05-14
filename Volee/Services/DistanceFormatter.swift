//
//  DistanceFormatter.swift
//  Volee
//
//  Converts a raw distance in miles to a display label.
//
//  Tara 2026-05-14: "nothing should say under 50 miles, it should
//  be <1 then the exact amount rounded to the nearest mile, so <1,
//  1, 2, 3, 4, 5, ... all the way up to 50, then 100, 150, 200".
//
//  Mapping:
//    < 1 mi       → "<1 mi away"
//    1 – 50 mi    → "N mi away"     (nearest whole number)
//    50 – 100 mi  → "100 mi away"
//    100 – 150 mi → "150 mi away"
//    150 – 200 mi → "200 mi away"
//    etc.         (round up to next 50-mi step past 50)
//

import Foundation

func vagueDistance(_ miles: Double) -> String {
    guard miles >= 0 else { return "Nearby" }
    if miles < 1.0 {
        return "<1 mi away"
    }
    if miles <= 50.0 {
        // Exact whole-mile granularity up through 50.
        let rounded = Int(miles.rounded())
        return "\(rounded) mi away"
    }
    // Past 50, bucket in 50-mi steps: anything over 50 -> "100 mi",
    // over 100 -> "150 mi", etc. Always rounds UP to the next step.
    let bucket = Int(((miles - 50.0) / 50.0).rounded(.up)) * 50 + 50
    return "\(bucket) mi away"
}
