//
//  IdentifiableImage.swift
//  Volee
//
//  Wraps UIImage so it can be used as the item in .fullScreenCover(item:).
//

import UIKit

struct IdentifiableImage: Identifiable {
    let id = UUID()
    let image: UIImage
}
