//
//  Theme.swift
//  Volee
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI

enum Theme {
    // Mauve + Terracotta (Club / Junior market) — Bold & Dramatic
    // Richer, more saturated colors for unmistakable terracotta/mauve feel
    static let purple   = Color(red: 155/255, green: 126/255, blue: 122/255) // #9B7E7A terra mauve
    static let gold     = Color(red: 198/255, green: 140/255, blue: 115/255) // #C68C73 bold terracotta
    static let headerBg = Color(red: 155/255, green: 126/255, blue: 122/255) // #9B7E7A rich mauve for headers

    static let bg       = Color(red: 215/255, green: 195/255, blue: 180/255) // #D7C3B4 warm tan/clay background
    static let card     = Color(red: 251/255, green: 245/255, blue: 242/255) // #FBF5F2 soft warm white
    static let text     = Color.primary
    static let sub      = Color.secondary
}
