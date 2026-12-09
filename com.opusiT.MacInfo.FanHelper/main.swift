//
//  main.swift
//  com.opusiT.MacInfo.FanHelper
//
//  Created by iTGemini on 28.11.2026.
//

import Foundation

class FanHelperDelegate: NSObject, NSXPCListenerDelegate, FanHelperProtocol {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: FanHelperProtocol.self)
        newConnection.exportedObject = self
        newConnection.resume()
        return true
    }

    func setFanSpeed(fanIndex: Int, targetRpm: Int, isManual: Bool, withReply reply: @escaping (Bool) -> Void) {
        let success = HCThermalReader.setFanSpeed(Int32(fanIndex), rpm: Int32(targetRpm), manualMode: isManual)
        reply(success)
    }

    func getVersion(withReply reply: @escaping (String) -> Void) {
        reply("1.0.0")
    }
}

let delegate = FanHelperDelegate()
let listener = NSXPCListener(machServiceName: "com.opusiT.MacInfo.FanHelper")
listener.delegate = delegate
listener.resume()

RunLoop.main.run()
