import Foundation
import AppKit
import SwiftUI
import CoreText

public enum DITFontWeight: String, CaseIterable {
    case regular = "Regular"
    case medium = "Medium"
    case semibold = "SemiBold"
    case bold = "Bold"
}

public enum FontManager {
    private static var registeredPostScriptNames: [DITFontWeight: String] = [:]
    private static var didRegister = false

    public static func registerBundledFonts() {
        guard !didRegister else { return }
        didRegister = true

        guard let fontsDir = locateFontsDirectory() else { return }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: fontsDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return
        }

        for url in items where url.pathExtension.lowercased() == "ttf" {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            if let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
               let desc = descriptors.first {
                let psName = CTFontDescriptorCopyAttribute(desc, kCTFontNameAttribute) as? String ?? ""
                let filename = url.deletingPathExtension().lastPathComponent.lowercased()
                let styleName = (CTFontDescriptorCopyAttribute(desc, kCTFontStyleNameAttribute) as? String ?? "").lowercased()

                let weight: DITFontWeight
                if filename.contains("bold") && !filename.contains("semi") {
                    weight = .bold
                } else if filename.contains("semibold") || styleName.contains("semibold") || styleName.contains("semi bold") {
                    weight = .semibold
                } else if filename.contains("medium") || styleName.contains("medium") {
                    weight = .medium
                } else {
                    weight = .regular
                }

                if !psName.isEmpty {
                    registeredPostScriptNames[weight] = psName
                }
            }
        }
    }

    public static func postScriptName(for weight: DITFontWeight) -> String? {
        registerBundledFonts()
        return registeredPostScriptNames[weight]
    }

    public static func verifyAllLoaded() -> [(weight: String, postScriptName: String)] {
        registerBundledFonts()
        var results: [(String, String)] = []
        for weight in DITFontWeight.allCases {
            if let ps = registeredPostScriptNames[weight] {
                let ctFont = CTFontCreateWithName(ps as CFString, 14, nil)
                let actualPS = CTFontCopyPostScriptName(ctFont) as String
                results.append((weight.rawValue, actualPS))
            }
        }
        return results
    }

    private static func locateFontsDirectory() -> URL? {
        let fm = FileManager.default
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("Fonts", isDirectory: true),
           fm.fileExists(atPath: resURL.path) {
            return resURL
        }
        let cwdFonts = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("Resources/Fonts", isDirectory: true)
        if fm.fileExists(atPath: cwdFonts.path) {
            return cwdFonts
        }
        return nil
    }
}

public enum DITFont {
    public static func regular(_ size: CGFloat) -> Font {
        customFont(.regular, size: size, fallbackWeight: .regular)
    }

    public static func medium(_ size: CGFloat) -> Font {
        customFont(.medium, size: size, fallbackWeight: .medium)
    }

    public static func semibold(_ size: CGFloat) -> Font {
        customFont(.semibold, size: size, fallbackWeight: .semibold)
    }

    public static func bold(_ size: CGFloat) -> Font {
        customFont(.bold, size: size, fallbackWeight: .bold)
    }

    private static func customFont(_ weight: DITFontWeight, size: CGFloat, fallbackWeight: Font.Weight) -> Font {
        if let psName = FontManager.postScriptName(for: weight) {
            return .custom(psName, size: size)
        }
        return .system(size: size, weight: fallbackWeight)
    }
}

public enum DITAssets {
    public static let expectedAssetNames = [
        "btn_import_primary",
        "btn_secondary_surface",
        "icon_a6700",
        "icon_pocket4",
        "app_icon",
        "prod_pocket4_off",
        "prod_pocket4_on",
        "prod_dji_drone_off",
        "prod_dji_drone_on",
        "prod_sony_off",
        "prod_sony_on",
        "prod_canon_off",
        "prod_canon_on",
        "prod_fujifilm_off",
        "prod_fujifilm_on",
        "prod_panasonic_off",
        "prod_panasonic_on",
        "lut_sample_photo"
    ]

    public static func image(named name: String) -> NSImage? {
        let fm = FileManager.default
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("Assets/\(name).png"),
           fm.fileExists(atPath: resURL.path),
           let img = NSImage(contentsOf: resURL) {
            return img
        }
        let cwdURL = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("Resources/Assets/\(name).png")
        if fm.fileExists(atPath: cwdURL.path), let img = NSImage(contentsOf: cwdURL) {
            return img
        }
        return nil
    }
}
