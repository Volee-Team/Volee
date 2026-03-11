//
//  LadderView.swift
//  The League
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct LadderView: View {
    var body: some View {
        NavigationStack {
            VStack {
                Text("Ladder coming soon")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.sub)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.bg)
            .navigationTitle("Ladder")
        }
    }
}

#Preview {
    LadderView()
}
