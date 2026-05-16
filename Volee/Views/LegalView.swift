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
    /// Counsel-authored EULA (replaces the prior MVP "Terms of Service"
    /// placeholder). Verbatim text lives in `LegalContent.eula` and
    /// the canonical .md source lives at `docs/legal/eula.md`.
    case eula    = "End User License Agreement"
    case privacy = "Privacy Policy"

    var id: String { rawValue }

    /// Date stamped on the version we're currently shipping. Bump
    /// whenever the underlying text changes (kept manually so we
    /// don't ship a stale "Updated …" stamp).
    var lastUpdated: String { "May 16, 2026" }

    /// Canonical hosted URL for this document. Nil means "in-app text
    /// is the only source." When set, LegalDocumentView shows a "View
    /// latest on web" link below the title. ASC's Privacy Policy URL
    /// MUST match `LegalDocument.privacy.canonicalURL`.
    ///
    /// TODO before App Store submit:
    ///   - Host docs/legal/*.md publicly (GitHub Pages on docs/ works).
    ///   - Plug the URLs in below.
    ///   - ASC: paste the privacy URL into App Information → Privacy
    ///     Policy URL, and (optionally) the EULA URL into the
    ///     Custom EULA field. Skip the Custom EULA field and Apple
    ///     uses the Standard EULA instead.
    var canonicalURL: URL? {
        switch self {
        case .eula:    return nil
        case .privacy: return nil
        }
    }

    /// Verbatim legal text. DO NOT inline edit / reformat here -
    /// update `docs/legal/<doc>.md` first, then paste into
    /// `LegalContent.swift`. The lawyer's wording must match what's
    /// hosted at `canonicalURL` word-for-word.
    var body: String {
        switch self {
        case .eula:    return LegalContent.eula
        case .privacy: return LegalContent.privacyPolicy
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
                                Image(systemName: doc == .eula ? "doc.text.fill" : "lock.shield.fill")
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

                    // Singles-only notice - only on the EULA doc.
                    // Surfaced here so anyone reading the rules sees
                    // the current scope of the product up front.
                    if document == .eula {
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
