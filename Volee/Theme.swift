//
//  Theme.swift
//  Volee
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI

enum Theme {
    // Lifted Mauve — warm cream bg, tinted cards, mauve & terracotta pop
    static let purple   = Color(red: 155/255, green: 126/255, blue: 122/255) // #9B7E7A terra mauve
    static let gold     = Color(red: 198/255, green: 140/255, blue: 115/255) // #C68C73 bold terracotta
    static let headerBg = Color(red: 155/255, green: 126/255, blue: 122/255) // #9B7E7A rich mauve for headers

    static let bg       = Color(red: 243/255, green: 237/255, blue: 233/255) // #F3EDE9 warm cream
    static let card     = Color(red: 255/255, green: 252/255, blue: 250/255) // #FFFCFA warm white — visible on bg
    static let text     = Color(red: 35/255, green: 30/255, blue: 30/255)    // #231E1E near-black, warm
    static let sub      = Color(red: 120/255, green: 108/255, blue: 103/255) // #786C67 warm mid-gray
}
