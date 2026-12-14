//
//  Bundle+Properties.swift
//  Runner
//
//  Created by Hiddify on 12/26/23.
//

import Foundation

extension Bundle {
    var serviceIdentifier: String {
        (infoDictionary?["SERVICE_IDENTIFIER"] as? String) ?? "com.hiddify.app"
    }
    
    var baseBundleIdentifier: String {
        if let id = bundleIdentifier, !id.isEmpty {
            for suffix in [".HiddifyPacketTunnel", ".HiddifyWidget"] where id.hasSuffix(suffix) {
                return String(id.dropLast(suffix.count))
            }
            return id
        }
        return (infoDictionary?["BASE_BUNDLE_IDENTIFIER"] as? String) ?? "apple.hiddify.com"
    }

    var packetTunnelBundleIdentifier: String {
        if let plugInsURL = builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(at: plugInsURL, includingPropertiesForKeys: nil) {
            for item in items where item.pathExtension == "appex" {
                if let extBundle = Bundle(url: item),
                   let extDict = extBundle.infoDictionary?["NSExtension"] as? [String: Any],
                   extDict["NSExtensionPointIdentifier"] as? String == "com.apple.networkextension.packet-tunnel",
                   let extId = extBundle.bundleIdentifier, !extId.isEmpty {
                    return extId
                }
            }
        }
        return baseBundleIdentifier + ".HiddifyPacketTunnel"
    }
}
