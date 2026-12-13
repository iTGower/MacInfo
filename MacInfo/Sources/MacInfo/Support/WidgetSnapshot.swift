//
//  WidgetSnapshot.swift
//  MacInfo
//
//  Created by iTGemini on 28.11.2026.
//

import Foundation
import AppKit

public struct WidgetSnapshot: Codable, Sendable {
    public let updatedAt: Date
    public let cpuUsage: Double?
    public let memoryPercentage: Double?
    public let memoryUsedText: String
    public let memoryTotalText: String
    public let gpuUsage: Double?
    public let cpuTemperature: Double?
    public let gpuTemperature: Double?
    public let ssdTemperature: Double?
    public let diskPercentage: Double?
    public let diskFreeText: String
    public let networkDownloadText: String
    public let networkUploadText: String
    public let fanSpeed: Int?
    public let batteryPercentage: Double?
    public let batteryPresent: Bool
    /// Language selected in the app; the sandboxed widget cannot read the app's defaults.
    public let language: String?

    public init(
        updatedAt: Date,
        cpuUsage: Double?,
        memoryPercentage: Double?,
        memoryUsedText: String,
        memoryTotalText: String,
        gpuUsage: Double?,
        cpuTemperature: Double?,
        gpuTemperature: Double? = nil,
        ssdTemperature: Double? = nil,
        diskPercentage: Double?,
        diskFreeText: String,
        networkDownloadText: String,
        networkUploadText: String,
        fanSpeed: Int?,
        batteryPercentage: Double?,
        batteryPresent: Bool,
        language: String?
    ) {
        self.updatedAt = updatedAt
        self.cpuUsage = cpuUsage
        self.memoryPercentage = memoryPercentage
        self.memoryUsedText = memoryUsedText
        self.memoryTotalText = memoryTotalText
        self.gpuUsage = gpuUsage
        self.cpuTemperature = cpuTemperature
        self.gpuTemperature = gpuTemperature
        self.ssdTemperature = ssdTemperature
        self.diskPercentage = diskPercentage
        self.diskFreeText = diskFreeText
        self.networkDownloadText = networkDownloadText
        self.networkUploadText = networkUploadText
        self.fanSpeed = fanSpeed
        self.batteryPercentage = batteryPercentage
        self.batteryPresent = batteryPresent
        self.language = language
    }

    public static let suiteName = "group.MacInfo.shared"
    public static let storageKey = "latestWidgetSnapshot"
    private static let pasteboardName = NSPasteboard.Name("com.opusiT.MacInfo.widgetSnapshot")
    private static let pasteboardType = NSPasteboard.PasteboardType("com.opusiT.MacInfo.json")

    private static var sharedFileURL: URL {
        return URL(fileURLWithPath: "/Users/Shared/MacInfoWidgetSnapshot.json")
    }

    public func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        // 1. Именованный NSPasteboard (не трогает обычный буфер Cmd+C/Cmd+V, но свободно проходит сквозь App Sandbox)
        let pb = NSPasteboard(name: Self.pasteboardName)
        pb.clearContents()
        pb.setData(data, forType: Self.pasteboardType)

        // 2. Файл в /Users/Shared
        try? data.write(to: Self.sharedFileURL, options: .atomic)
    }

    public static func load() -> WidgetSnapshot? {
        // 1. Читаем из именованного NSPasteboard (работает в App Sandbox при локальной подписи)
        let pb = NSPasteboard(name: pasteboardName)
        if let data = pb.data(forType: pasteboardType),
           let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) {
            return snapshot
        }

        // 2. Пробуем файл в /Users/Shared
        if let data = try? Data(contentsOf: sharedFileURL),
           let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) {
            return snapshot
        }

        return nil
    }

    public static let placeholder = WidgetSnapshot(
        updatedAt: .now,
        cpuUsage: 12,
        memoryPercentage: 64,
        memoryUsedText: "10.2 GB",
        memoryTotalText: "16 GB",
        gpuUsage: 8,
        cpuTemperature: 44,
        gpuTemperature: 41,
        ssdTemperature: 36,
        diskPercentage: 40,
        diskFreeText: "148 GB",
        networkDownloadText: "2.4 MB/s",
        networkUploadText: "0.3 MB/s",
        fanSpeed: 1000,
        batteryPercentage: 85,
        batteryPresent: false,
        language: nil
    )
}
