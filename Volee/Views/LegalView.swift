//
//  LegalView.swift
//  Volee
//
//  In-app Terms of Service and Privacy Policy. The body strings here are
//  the current MVP wording; the canonical hosted versions go behind
//  `LegalDocument.canonicalURL` once we have public Notion / GitHub
//  Pages / docs.volee.app pages live.
//
//  App Store Connect REQUIRES a Privacy Policy URL. To submit:
//    1. Host `docs/legal/privacy-policy.md` and `docs/legal/terms-of-service.md`
//       somewhere publicly readable.
//    2. Plug the privacy URL into ASC → App Information → Privacy Policy URL.
//    3. Update LegalDocument.canonicalURL below so the in-app "View
//       latest on web" link points to the same page (so users always
//       get the freshest version regardless of which app build they're
//       on).
//

import SwiftUI

enum LegalDocument: String, CaseIterable, Identifiable {
    case terms   = "Terms of Service"
    case privacy = "Privacy Policy"

    var id: String { rawValue }

    var lastUpdated: String { "May 3, 2026" }

    /// Canonical hosted URL for this document. Nil means "in-app text
    /// is the only source." When set, LegalDocumentView shows a "View
    /// latest on web" link below the title. ASC's Privacy Policy URL
    /// MUST match `LegalDocument.privacy.canonicalURL`.
    ///
    /// TODO before App Store submit:
    ///   - Replace nil with the hosted URLs.
    ///   - Update LAUNCH.md to reflect the live URLs.
    var canonicalURL: URL? {
        switch self {
        case .terms:   return nil
        case .privacy: return nil
        }
    }

    var body: String {
        switch self {
        case .terms:
            return """
            By using Volee you agree to:

            • Volee is a tennis ladder and match-coordination service. Matches are organized by users; we don't run leagues, certify ratings, or arbitrate disputes.

            • You're responsible for your own account, your own conduct on the courts, and any content you post. Don't harass other players, don't post anything illegal, don't pretend to be someone you're not.

            • Junior accounts are intended for users under 18 with a parent or guardian's awareness. Family accounts allow one paying adult to manage multiple sub-accounts (spouse, kids). The paying adult is the "owner" of every sub-account on the plan.

            • Subscriptions auto-renew through Apple. Cancel any time in iOS Settings → Apple ID → Subscriptions. Billing is handled by Apple, not Volee.

            • We can suspend or remove accounts that violate these terms or that put other users at risk.

            • Volee is provided "as is." Use it at your own discretion. We don't guarantee uptime, accuracy of ladder rankings, or that any particular match will happen.

            • These terms can change. We'll surface meaningful changes in-app before they take effect.

            Final wording is being reviewed by counsel - this version describes the rules we operate under today. If you have questions, email feedback through Settings → Submit Feedback.
            """
        case .privacy:
            return """
            What we collect:

            • Email address (for sign-in and password reset).
            • Display name, username, city, optional photo, optional bio.
            • Date of birth (used to place adults on the NTRP ladder vs juniors on the Volee tier ladder).
            • Match history, ladder rank, friend list, and the messages you send through the app.
            • Approximate location ONLY when you opt into "nearby challenge alerts" - used to surface open challenges in your area.

            What we do with it:

            • Show your profile to other players in your tier and city so they can challenge you.
            • Compute your ladder rank from match results.
            • Send push notifications you've opted into (challenges, score requests, friend requests).
            • Diagnose bugs you report through the in-app feedback form.

            What we don't do:

            • We don't sell your data.
            • We don't share your data with advertisers.
            • We don't email you outside of password resets and account-critical messages.

            Junior accounts:

            • Kids' synthetic email addresses (used internally to authenticate) are NEVER displayed in the app and are not used for any messaging.
            • Password resets for kids route to the family owner's email.
            • A parent can remove a kid account at any time from Settings → Family Plan.

            Your data, your control:

            • Edit or delete your profile from Settings.
            • Request a full account deletion by emailing us (in-app feedback works fine).

            This policy can change. Final wording is being reviewed by counsel.
            """
        }
    }
}

/// Settings → Legal landing page. Two rows, each opens the corresponding
/// document in a scrollable view.
struct LegalView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(title: "Legal", leading: { VoleeBackButton { dismiss() } })

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(LegalDocument.allCases) { doc in
                        NavigationLink {
                            LegalDocumentView(document: doc)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: doc == .terms ? "doc.text.fill" : "lock.shield.fill")
                                    .font(.system(size: 18))
                                    .foregroundStyle(Theme.purple)
                                    .frame(width: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(doc.rawValue)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                    Text("Updated \(doc.lastUpdated)")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.sub)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                            }
                            .padding(14)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14)
                                .stroke(Theme.gold.opacity(0.4), lineWidth: 1))
                        }
                        .buttonStyle(.haptic)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
            }
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Long-form scrollable text for one document.
struct LegalDocumentView: View {
    let document: LegalDocument
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(title: document.rawValue, leading: { VoleeBackButton { dismiss() } })

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Updated \(document.lastUpdated)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(0.8)
                            .textCase(.uppercase)
                        Spacer()
                        // "View latest on web" link - only renders when
                        // the hosted canonical URL is configured. Falls
                        // back silently to in-app only when nil.
                        if let url = document.canonicalURL {
                            Link(destination: url) {
                                HStack(spacing: 4) {
                                    Text("View latest on web")
                                        .font(.system(size: 12, weight: .semibold))
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundStyle(Theme.purple)
                            }
                        }
                    }

                    // Singles-only notice - only on the Terms doc.
                    // Surfaced here so anyone reading the rules sees
                    // the current scope of the product up front.
                    if document == .terms {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "figure.tennis")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.purple)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Singles only")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(Theme.text)
                                Text("Volee currently supports singles matches only. Doubles support is coming soon.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.sub)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.purple.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Theme.purple.opacity(0.30), lineWidth: 1)
                        )
                    }

                    Text(document.body)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }
}
