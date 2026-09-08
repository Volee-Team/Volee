//
//  Profile+Doubles.swift
//  Volee
//

import Foundation

extension Profile {
    /// Who the doubles surfaces (Home card, Ladder switch, Flex Play) show for.
    ///
    /// Not `isAdult`: that is `ntrp != nil`, which would hide doubles from an
    /// adult who hasn't rated yet — the one player the enrollment screen's
    /// "add your NTRP" hint exists for, and someone who can play Flex today
    /// (REQ-FP4 opens Flex to every player). A junior always has a tier; a
    /// managing parent has no tennis identity at all.
    var canPlayDoubles: Bool {
        tier == nil && is_managing_parent != true
    }
}
