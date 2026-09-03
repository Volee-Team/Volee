//
//  DoublesChallenge+CardTint.swift
//  Volee
//
//  The doubles half of Challenge+CardTint. Same rule — a state picks a base
//  colour, the card fills at 0.07 and borders at 0.40, and the dead states
//  stay on cream — so a doubles row in the Challenges tab washes exactly like
//  the singles row above it. The one deliberate difference is the slot for an
//  agreed, upcoming match: singles uses the brand colour, doubles uses
//  Theme.doubles (John 2026-09-03: same formatting, different colour).
//

import SwiftUI

extension DoublesChallenge {
    var cardTint: (fill: Color, border: Color) {
        let base: Color = {
            switch stateEnum ?? .sent {
            case .reported:                    return Theme.ochre      // score pending
            case .confirmed:                   return Theme.sage       // completed
            case .accepted, .scheduled, .played: return Theme.doubles  // agreed / upcoming
            case .sent:                        return Theme.terracotta // pending
            case .declined, .expired, .cancelled: return .clear
            }
        }()
        if base == .clear {
            return (Theme.card, Theme.gold.opacity(0.5))
        }
        return (base.opacity(0.07), base.opacity(0.40))
    }
}
