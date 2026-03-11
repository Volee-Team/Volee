//
//  RatingEngine.swift
//  The League
//
//  Created by Alexander Epstein on 3/11/26.
//

import Foundation

enum LeagueDivision: String, Codable {
    case challenger = "Orange Rec (Challenger)"
    case competitor = "Orange Tourney (Competitor)"
    case advanced = "Green Rec (Advanced)"
    case elite = "Green Tourney (Elite)"
    case performance = "Yellow Rec (Performance)"
    case national = "Yellow Tourney (National)"
    case unassigned = "Unassigned"
}

struct RatingEngine {
    
    /// Calculates the appropriate division based on user inputs and overrides
    static func calculateDivision(
        ballType: String?,
        track: String?,
        serve: String?,
        experience: String?
    ) -> LeagueDivision {
        guard let ball = ballType, let track = track else { return .unassigned }
        
        let requestedTournament = track == PlayerTrack.tournament.rawValue
        
        // Reality Check Overrides:
        // If a player wants Tournament but has no match experience or a weak serve, force them to Rec.
        let hasNoRealMatchExperience = experience == MatchExperience.none.rawValue || experience == MatchExperience.practice.rawValue
        let hasWeakServe = serve == ServeQuality.working.rawValue
        
        let actualTrackIsTournament = requestedTournament && !hasNoRealMatchExperience && !hasWeakServe
        
        // Assign Bucket
        switch ball {
        case BallType.orange.rawValue:
            return actualTrackIsTournament ? .competitor : .challenger
        case BallType.green.rawValue:
            return actualTrackIsTournament ? .elite : .advanced
        case BallType.yellow.rawValue:
            return actualTrackIsTournament ? .national : .performance
        default:
            return .unassigned
        }
    }
    
    /// Assigns a baseline starting ELO / Rating based on the calculated division
    static func calculateStartingRating(for division: LeagueDivision) -> Double {
        switch division {
        case .challenger: return 500.0
        case .competitor: return 800.0
        case .advanced: return 1000.0
        case .elite: return 1300.0
        case .performance: return 1500.0
        case .national: return 1800.0
        case .unassigned: return 0.0
        }
    }
}
