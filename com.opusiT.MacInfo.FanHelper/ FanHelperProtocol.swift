//
//  FanHelperProtocol.swift
//  MacInfo
//
//  Created by iTGemini on 28.11.2026.
//

import Foundation

@objc(FanHelperProtocol)
protocol FanHelperProtocol {
    func setFanSpeed(fanIndex: Int, targetRpm: Int, isManual: Bool, withReply reply: @escaping (Bool) -> Void)
    func getVersion(withReply reply: @escaping (String) -> Void)
}
