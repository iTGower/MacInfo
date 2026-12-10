//
//  MemoryDetector.swift
//  MacInfo
//
//  Created by iTGemini on 10.12.2026.
//

import Foundation

public enum MemoryDetector {
    public static func detectSuffix() -> String? {
        guard let output = runSystemProfiler() else { return nil }
        let parsed = parse(output)
        return parsed.isEmpty ? nil : parsed
    }

    private static func runSystemProfiler() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPMemoryDataType"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(data: data, encoding: .utf8)
    }

    private static func parse(_ content: String) -> String {
        var speed = ""
        var type = ""

        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if speed.isEmpty, trimmed.hasPrefix("Speed:") {
                let value = valueAfterColon(trimmed)
                if isUseful(value) {
                    speed = value
                }
            } else if type.isEmpty, trimmed.hasPrefix("Type:") {
                let value = valueAfterColon(trimmed)
                if isUseful(value) {
                    type = value
                }
            }

            if !speed.isEmpty && !type.isEmpty {
                break
            }
        }

        return [speed, type]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func valueAfterColon(_ line: String) -> String {
        line.components(separatedBy: ":")
            .dropFirst()
            .joined(separator: ":")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func isUseful(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        let lower = value.lowercased()
        return lower != "empty" && lower != "unknown" && lower != "n/a"
    }
}
