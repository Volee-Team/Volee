//
//  VoleeHeader.swift
//  Volee
//
//  Custom navigation header that replaces the system toolbar on main screens.
//  iOS 26 adds Liquid Glass pills behind every ToolbarItem button (profile
//  avatar, back chevron, settings gear) and UIKit appearance proxies don't
//  reach SwiftUI's new toolbar renderer. The only reliable way to keep the
//  earth palette is to hide the system bar and draw our own.
//

import SwiftUI

struct VoleeHeader<Leading: View, Trailing: View>: View {
    let title: String
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        ZStack {
            // Title sits in the center of the full bar width, independent of
            // what's in the leading/trailing slots. This keeps every tab's
            // title truly centered even when the slots have different content.
            Text(title)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Theme.text)
                .lineLimit(1)

            HStack(spacing: 8) {
                leading()
                Spacer()
                trailing()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        // Same color as the gradient top so the header blends into the page
        // - no hairline, no seam, reads as one continuous surface.
        .background(Theme.bgGradientTop)
    }
}

// Convenience overloads so views don't have to specify empty slots
extension VoleeHeader where Leading == EmptyView {
    init(title: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.leading = { EmptyView() }
        self.trailing = trailing
    }
}

extension VoleeHeader where Trailing == EmptyView {
    init(title: String, @ViewBuilder leading: @escaping () -> Leading) {
        self.title = title
        self.leading = leading
        self.trailing = { EmptyView() }
    }
}

extension VoleeHeader where Leading == EmptyView, Trailing == EmptyView {
    init(title: String) {
        self.title = title
        self.leading = { EmptyView() }
        self.trailing = { EmptyView() }
    }
}

// MARK: - Convenience pieces for the header content

/// Back chevron that uses our palette. Drop into a VoleeHeader's leading slot.
struct VoleeBackButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                Text("Back")
                    .font(.system(size: 17, weight: .medium))
            }
            .foregroundStyle(Theme.purple)
            .contentShape(Rectangle())
        }
        .buttonStyle(.haptic)
    }
}
