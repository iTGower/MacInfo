//
//  GPUDetector.swift
//  MacInfo
//
//  Created by iTGemini on 10.12.2026.
//

import Foundation

public enum GPUDetector {
    public static func detect() -> String? {
        guard let output = runSystemProfiler() else { return nil }
        let parsed = parse(output)
        return parsed.isEmpty ? nil : parsed
    }

    private static func runSystemProfiler() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["SPDisplaysDataType"]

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
        let lines = content.components(separatedBy: .newlines)
        var chipset = ""
        var vram = ""
        var metal = ""
        var gpuSectionHeader = ""

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if gpuSectionHeader.isEmpty,
               line.hasPrefix("    "), !line.hasPrefix("     "),
               trimmed.hasSuffix(":"), trimmed.count > 1 {
                let headerName = cleanVendor(String(trimmed.dropLast()))
                if !headerName.isEmpty {
                    gpuSectionHeader = headerName
                }
            }

            if chipset.isEmpty, trimmed.hasPrefix("Chipset Model:") {
                let value = valueAfterColon(trimmed)
                if !value.isEmpty {
                    chipset = cleanVendor(value)
                }
            } else if vram.isEmpty, trimmed.hasPrefix("VRAM") {
                let value = valueAfterColon(trimmed)
                if !value.isEmpty {
                    vram = value
                }
            } else if metal.isEmpty, trimmed.hasPrefix("Metal Support:") {
                let value = valueAfterColon(trimmed)
                if !value.isEmpty {
                    metal = value
                }
            }

            if trimmed == "Displays:" {
                break
            }
        }

        if chipset.isEmpty {
            chipset = gpuSectionHeader
        }

        var result = chipset
        if !vram.isEmpty {
            result += " \(vram)"
        }
        if !metal.isEmpty {
            result += " (\(metal))"
        }

        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func valueAfterColon(_ line: String) -> String {
        line.components(separatedBy: ":")
            .dropFirst()
            .joined(separator: ":")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func cleanVendor(_ name: String) -> String {
        name.replacingOccurrences(of: "Intel ", with: "")
            .replacingOccurrences(of: "NVIDIA ", with: "")
            .replacingOccurrences(of: "AMD ", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}
