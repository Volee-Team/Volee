//
//  MainView.swift
//  The League
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct MainView: View {
    @ObservedObject var auth: AuthViewModel

    var body: some View {
        VStack(spacing: 12) {
            Text("Logged in ✅")
            Button("Sign out") {
                Task { await auth.signOut() }
            }
        }
        .padding()
    }
}
