//
//  ToastView.swift
//  Volee
//

import SwiftUI

// MARK: - Toast Model

struct ToastData: Equatable {
    let icon: String
    let message: String
    var color: Color = Theme.purple
}

// MARK: - Toast View

struct ToastView: View {
    let data: ToastData

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: data.icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
            Text(data.message)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(data.color)
        .clipShape(Capsule())
        .shadow(color: data.color.opacity(0.4), radius: 10, y: 4)
    }
}

// MARK: - Toast Modifier

struct ToastModifier: ViewModifier {
    @Binding var toast: ToastData?

    func body(content: Content) -> some View {
        ZStack(alignment: .bottom) {
            content
            if let t = toast {
                ToastView(data: t)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(999)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                            withAnimation(.easeInOut(duration: 0.3)) { toast = nil }
                        }
                    }
            }
        }
        .animation(.spring(duration: 0.35), value: toast)
    }
}

extension View {
    func toast(_ toast: Binding<ToastData?>) -> some View {
        modifier(ToastModifier(toast: toast))
    }
}
