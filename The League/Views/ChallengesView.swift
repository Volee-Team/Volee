//
//  ChallengesView.swift
//  The League
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct ChallengesView: View {
    var body: some View {
        NavigationStack {
            VStack {
                Text("Challenges coming soon")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
            .navigationTitle("Challenges")
        }
    }
}

#Preview {
    ChallengesView()
}
