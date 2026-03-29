//
//  Untitled.swift
//  The League
//
//  Created by Alexander Epstein on 3/15/26.
//

import SwiftUI

struct PlayerProfileView: View {
    let profile: Profile
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                
                ScrollView {
                    VStack(spacing: 24) {
                        // Header
                        VStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.fill")
                                .resizable()
                                .frame(width: 100, height: 100)
                                .foregroundStyle(Theme.purple)
                            
                            Text(profile.display_name)
                                .font(.title.bold())
                            
                            Text(profile.division ?? "Unassigned Division")
                                .font(.headline)
                                .foregroundStyle(Theme.purple)
                        }
                        
                        // Bio Card
                        if let bio = profile.bio, !bio.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("About Player")
                                    .font(.caption.bold())
                                    .foregroundStyle(Theme.sub)
                                    .textCase(.uppercase)
                                
                                Text(bio)
                                    .font(.body)
                                    .foregroundStyle(Theme.text)
                            }
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                        }
                        
                        // Technical Details
                        VStack(spacing: 16) {
                            DetailRow(title: "Match Experience", value: profile.match_experience ?? "-")
                            DetailRow(title: "Serve Quality", value: profile.serve_quality ?? "-")
                            DetailRow(title: "Spin Style", value: profile.topspin_skill ?? "-")
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                    .padding()
                }
            }
            .navigationTitle("Player Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
