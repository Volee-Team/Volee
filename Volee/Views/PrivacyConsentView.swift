//
//  PrivacyConsentView.swift
//  Volee
//

import SwiftUI

struct PrivacyConsentView: View {
    var onAgreed: () -> Void

    @State private var agreedToTerms = false
    @State private var agreedToAge = false
    @State private var agreedToConduct = false

    private var canContinue: Bool {
        agreedToTerms && agreedToAge && agreedToConduct
    }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 28) {

                    // Header
                    VStack(spacing: 10) {
                        Image(systemName: "shield.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(Theme.purple)

                        Text("Before You Play")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(Theme.text)

                        Text("Please read and agree to the following before joining the Volee community.")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.sub)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 12)
                    }
                    .padding(.top, 40)

                    // Consent Cards
                    VStack(spacing: 14) {
                        ConsentCheckRow(
                            icon: "doc.text.fill",
                            title: "Terms & Privacy",
                            description: "I agree to Volee's Terms of Service and Privacy Policy. My data may be used to match me with nearby players and improve the app experience.",
                            isChecked: $agreedToTerms
                        )

                        ConsentCheckRow(
                            icon: "person.fill.checkmark",
                            title: "Age & Eligibility",
                            description: "I confirm that I am 13 years of age or older, or that I am a parent or guardian creating this account on behalf of a minor with full awareness of its content.",
                            isChecked: $agreedToAge
                        )

                        ConsentCheckRow(
                            icon: "hand.raised.fill",
                            title: "Community Standards",
                            description: "I agree to treat all players with respect. Volee has a zero-tolerance policy for harassment, hate speech, or unsportsmanlike conduct. Violations may result in account removal.",
                            isChecked: $agreedToConduct
                        )
                    }

                    // Disclaimer
                    Text("⚠️ Volee is a community platform connecting tennis players. Match results, ratings, and rankings are generated algorithmically and are intended for recreational and competitive use within the app. Volee does not guarantee the accuracy of skill assessments and is not affiliated with the UTR, USTA, or any official tennis governing body. Play safely and always meet in public, well-lit locations.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub.opacity(0.75))
                        .multilineTextAlignment(.leading)
                        .padding(14)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    // Continue Button
                    Button {
                        onAgreed()
                    } label: {
                        Text("I Agree — Let's Play")
                            .font(.system(size: 17, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .foregroundStyle(.white)
                            .background(canContinue ? Theme.purple : Theme.purple.opacity(0.35))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(!canContinue)

                    Spacer(minLength: 32)
                }
                .padding(.horizontal, 20)
            }
        }
    }
}

