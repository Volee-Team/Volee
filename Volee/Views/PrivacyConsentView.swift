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
                        ConsentRow(
                            icon: "doc.text.fill",
                            title: "Terms & Privacy",
                            description: "I agree to Volee's Terms of Service and Privacy Policy. My data may be used to match me with nearby players and improve the app experience.",
                            isChecked: $agreedToTerms
                        )

                        ConsentRow(
                            icon: "person.fill.checkmark",
                            title: "Age & Eligibility",
                            description: "I confirm that I am 13 years of age or older, or that I am a parent or guardian creating this account on behalf of a minor with full awareness of its content.",
                            isChecked: $agreedToAge
                        )

                        ConsentRow(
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

// MARK: - Consent Checkbox Row

private struct ConsentRow: View {
    let icon: String
    let title: String
    let description: String
    @Binding var isChecked: Bool

    var body: some View {
        Button {
            withAnimation(.spring(duration: 0.2)) {
                isChecked.toggle()
            }
        } label: {
            HStack(alignment: .top, spacing: 14) {
                // Checkbox
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isChecked ? Theme.purple : Theme.bg)
                        .frame(width: 24, height: 24)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(isChecked ? Theme.purple : Theme.sub.opacity(0.4), lineWidth: 1.5)
                        )
                    if isChecked {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: icon)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.purple)
                        Text(title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                    }
                    Text(description)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.sub)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .background(isChecked ? Theme.purple.opacity(0.06) : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isChecked ? Theme.purple.opacity(0.3) : Theme.gold.opacity(0.3), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.2), value: isChecked)
    }
}
