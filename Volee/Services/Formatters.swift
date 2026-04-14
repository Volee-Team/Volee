//
//  Formatters.swift
//  Volee
//

import Foundation

/// Shared ordinal formatter: 1 → "1st", 2 → "2nd", 11 → "11th", etc.
func ordinal(_ n: Int) -> String {
    let ones = n % 10
    let tens = (n / 10) % 10
    let suffix: String
    if tens == 1        { suffix = "th" }
    else if ones == 1   { suffix = "st" }
    else if ones == 2   { suffix = "nd" }
    else if ones == 3   { suffix = "rd" }
    else                { suffix = "th" }
    return "\(n)\(suffix)"
}
