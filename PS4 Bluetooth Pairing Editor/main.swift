import Cocoa
import IOKit
import IOKit.usb
import IOBluetooth

struct ControllerProfile {
    let name: String
    let vendorID: Int
    let productID: Int
    let getMACReport: UInt16
    let setMACReport: UInt16
    let reportLength: Int
    let macOffset: Int
}

class UniversalControllerManager {
    static let profiles: [ControllerProfile] = [
        // Genuine Sony Controllers
        ControllerProfile(name: "PS3 DualShock 3", vendorID: 0x054C, productID: 0x0268,
                         getMACReport: 0x03F2, setMACReport: 0x03F5, reportLength: 18, macOffset: 2),
        ControllerProfile(name: "PS4 DualShock 4 v1", vendorID: 0x054C, productID: 0x05C4,
                         getMACReport: 0x0312, setMACReport: 0x0313, reportLength: 16, macOffset: 1),
        ControllerProfile(name: "PS4 DualShock 4 v2", vendorID: 0x054C, productID: 0x09CC,
                         getMACReport: 0x0312, setMACReport: 0x0313, reportLength: 16, macOffset: 1),
        
        // Xbox VID Hybrid Controllers (PS3-style with Xbox VID)
        // These look like PS3 but report Microsoft VID - use PS3 pairing protocol
        ControllerProfile(name: "Hybrid Xbox/PS3 (0x028e)", vendorID: 0x045E, productID: 0x028e,
                         getMACReport: 0x03F2, setMACReport: 0x03F5, reportLength: 18, macOffset: 2),
        ControllerProfile(name: "Hybrid Xbox/PS3 (0x02d1)", vendorID: 0x045E, productID: 0x02d1,
                         getMACReport: 0x03F2, setMACReport: 0x03F5, reportLength: 18, macOffset: 2),
        ControllerProfile(name: "Hybrid Xbox/PS3 (0x02dd)", vendorID: 0x045E, productID: 0x02dd,
                         getMACReport: 0x03F2, setMACReport: 0x03F5, reportLength: 18, macOffset: 2),
        
        // Generic Chinese PS3 Clones
        ControllerProfile(name: "Generic PS3-style (0x0810)", vendorID: 0x0810, productID: 0x0001,
                         getMACReport: 0x03F2, setMACReport: 0x03F5, reportLength: 18, macOffset: 2),
        ControllerProfile(name: "Generic PS3-style (0x0810)", vendorID: 0x0810, productID: 0x0003,
                         getMACReport: 0x03F2, setMACReport: 0x03F5, reportLength: 18, macOffset: 2),
        ControllerProfile(name: "Generic PS3-style (0x2563)", vendorID: 0x2563, productID: 0x0523,
                         getMACReport: 0x03F2, setMACReport: 0x03F5, reportLength: 18, macOffset: 2),
    ]
    
    var detectedProfile: ControllerProfile?
    
    func findAnyController() -> (device: io_service_t, profile: ControllerProfile)? {
        for profile in UniversalControllerManager.profiles {
            if let device = findController(vendorID: profile.vendorID, productID: profile.productID) {
                detectedProfile = profile
                return (device, profile)
            }
        }
        return nil
    }
    
    func findController(vendorID: Int, productID: Int) -> io_service_t? {
        let matchingDict = IOServiceMatching("IOUSBDevice") as NSMutableDictionary
        matchingDict["idVendor"] = vendorID
        matchingDict["idProduct"] = productID
        
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(0, matchingDict, &iterator)
        
        guard result == KERN_SUCCESS else { return nil }
        
        let service = IOIteratorNext(iterator)
        IOObjectRelease(iterator)
        
        return service != 0 ? service : nil
    }
    
    func getDeviceInterface(from device: io_service_t) -> UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface>?>? {
        var deviceInterface: UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface>?>?
        var plugInInterface: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        
        let plugInType = CFUUIDGetConstantUUIDWithBytes(
            nil,
            0x9d, 0xc7, 0xb7, 0x80, 0x9e, 0xc0, 0x11, 0xD4,
            0xa5, 0x4f, 0x00, 0x0a, 0x27, 0x05, 0x28, 0x61
        )
        
        let interfaceType = CFUUIDGetConstantUUIDWithBytes(
            nil,
            0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4,
            0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F
        )
        
        let deviceInterfaceID = CFUUIDGetConstantUUIDWithBytes(
            nil,
            0x5c, 0x81, 0x87, 0xd0, 0x9e, 0xf3, 0x11, 0xD4,
            0x8b, 0x45, 0x00, 0x0a, 0x27, 0x05, 0x28, 0x61
        )
        
        let result = IOCreatePlugInInterfaceForService(
            device,
            plugInType,
            interfaceType,
            &plugInInterface,
            &score
        )
        
        guard result == KERN_SUCCESS, let plugIn = plugInInterface else { return nil }
        
        let queryResult = withUnsafeMutablePointer(to: &deviceInterface) {
            $0.withMemoryRebound(to: Optional<LPVOID>.self, capacity: 1) {
                plugIn.pointee?.pointee.QueryInterface(
                    plugIn,
                    CFUUIDGetUUIDBytes(deviceInterfaceID),
                    $0
                )
            }
        }
        
        plugIn.pointee?.pointee.Release(plugIn)
        
        guard queryResult == S_OK else { return nil }
        
        return deviceInterface
    }
    
    func readControllerMAC(from device: io_service_t, profile: ControllerProfile) -> String? {
        guard let deviceInterface = getDeviceInterface(from: device) else { return nil }
        guard let interface = deviceInterface.pointee?.pointee else { return nil }
        
        _ = interface.USBDeviceOpen(deviceInterface)
        
        var request = IOUSBDevRequest()
        request.bmRequestType = 0xA1
        request.bRequest = 0x01
        request.wValue = 0x03F5
        request.wIndex = 0
        request.wLength = 8
        
        var buffer = [UInt8](repeating: 0, count: 8)
        request.pData = UnsafeMutableRawPointer(mutating: buffer)
        
        let transferResult = interface.DeviceRequest(deviceInterface, &request)
        
        interface.USBDeviceClose(deviceInterface)
        interface.Release(deviceInterface)
        
        guard transferResult == kIOReturnSuccess else { return nil }
        
        let macBytes = Array(buffer[2..<8])
        return macBytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
    
    func readMasterMAC(from device: io_service_t, profile: ControllerProfile) -> String? {
        guard let deviceInterface = getDeviceInterface(from: device) else { return nil }
        guard let interface = deviceInterface.pointee?.pointee else { return nil }
        
        _ = interface.USBDeviceOpen(deviceInterface)
        
        var request = IOUSBDevRequest()
        request.bmRequestType = 0xA1
        request.bRequest = 0x01
        request.wValue = profile.getMACReport
        request.wIndex = 0
        request.wLength = UInt16(profile.reportLength)
        
        var buffer = [UInt8](repeating: 0, count: profile.reportLength)
        request.pData = UnsafeMutableRawPointer(mutating: buffer)
        
        let transferResult = interface.DeviceRequest(deviceInterface, &request)
        
        interface.USBDeviceClose(deviceInterface)
        interface.Release(deviceInterface)
        
        guard transferResult == kIOReturnSuccess else { return nil }
        
        let macBytes = Array(buffer[profile.macOffset..<(profile.macOffset + 6)])
        return macBytes.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
    
    func writeMasterMAC(_ macAddress: String, to device: io_service_t, profile: ControllerProfile) -> Bool {
        guard let deviceInterface = getDeviceInterface(from: device) else { return false }
        guard let interface = deviceInterface.pointee?.pointee else { return false }
        
        let macComponents = macAddress.split(separator: ":").compactMap { UInt8($0, radix: 16) }
        guard macComponents.count == 6 else {
            interface.Release(deviceInterface)
            return false
        }
        
        _ = interface.USBDeviceOpen(deviceInterface)
        
        var request = IOUSBDevRequest()
        request.bmRequestType = 0x21
        request.bRequest = 0x09
        request.wValue = profile.setMACReport
        request.wIndex = 0
        
        var buffer: [UInt8]
        if profile.name.contains("PS4") {
            request.wLength = 23
            buffer = [0x13, 0x00] + macComponents + Array(repeating: 0, count: 15)
        } else {
            request.wLength = 23
            buffer = [0x01, 0x00] + macComponents + Array(repeating: 0, count: 15)
        }
        
        request.pData = UnsafeMutableRawPointer(mutating: &buffer)
        
        let transferResult = interface.DeviceRequest(deviceInterface, &request)
        
        interface.USBDeviceClose(deviceInterface)
        interface.Release(deviceInterface)
        
        return transferResult == kIOReturnSuccess
    }
    
    func getMacBluetoothAddress() -> String? {
        let defaults = IOBluetoothHostController.default()
        guard let addressString = defaults?.addressAsString() else { return nil }
        return addressString.uppercased()
    }
}

class ViewController: NSViewController {
    let manager = UniversalControllerManager()
    
    var controllerTypeLabel: NSTextField!
    var controllerMACLabel: NSTextField!
    var currentMasterLabel: NSTextField!
    var statusLabel: NSTextField!
    var esp32MACField: NSTextField!
    var customMACField: NSTextField!
    var macBTLabel: NSTextField!
    
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 520))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        
        let titleLabel = NSTextField(labelWithString: "Universal PlayStation Controller Pairing Tool")
        titleLabel.font = NSFont.boldSystemFont(ofSize: 20)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        titleLabel.frame = NSRect(x: 50, y: 460, width: 500, height: 30)
        view.addSubview(titleLabel)
        
        let subtitleLabel = NSTextField(labelWithString: "For ESP32 RC Car Projects & More")
        subtitleLabel.font = NSFont.systemFont(ofSize: 14)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center
        subtitleLabel.frame = NSRect(x: 50, y: 435, width: 500, height: 20)
        view.addSubview(subtitleLabel)
        
        let instructionLabel = NSTextField(labelWithString: "Connect controller via USB")
        instructionLabel.font = NSFont.systemFont(ofSize: 16)
        instructionLabel.textColor = .labelColor
        instructionLabel.alignment = .center
        instructionLabel.frame = NSRect(x: 50, y: 400, width: 500, height: 25)
        view.addSubview(instructionLabel)
        
        controllerTypeLabel = NSTextField(labelWithString: "Controller: Not detected")
        controllerTypeLabel.font = NSFont.systemFont(ofSize: 14)
        controllerTypeLabel.textColor = .systemGreen
        controllerTypeLabel.alignment = .center
        controllerTypeLabel.frame = NSRect(x: 50, y: 365, width: 500, height: 20)
        view.addSubview(controllerTypeLabel)
        
        controllerMACLabel = NSTextField(labelWithString: "Controller MAC: Not detected")
        controllerMACLabel.font = NSFont.systemFont(ofSize: 13)
        controllerMACLabel.textColor = .labelColor
        controllerMACLabel.alignment = .center
        controllerMACLabel.frame = NSRect(x: 50, y: 345, width: 500, height: 18)
        view.addSubview(controllerMACLabel)
        
        currentMasterLabel = NSTextField(labelWithString: "Paired to: Not detected")
        currentMasterLabel.font = NSFont.systemFont(ofSize: 13)
        currentMasterLabel.textColor = .labelColor
        currentMasterLabel.alignment = .center
        currentMasterLabel.frame = NSRect(x: 50, y: 325, width: 500, height: 18)
        view.addSubview(currentMasterLabel)
        
        macBTLabel = NSTextField(labelWithString: "This Mac's Bluetooth: Enter manually below if needed")
        macBTLabel.font = NSFont.systemFont(ofSize: 12)
        macBTLabel.textColor = .secondaryLabelColor
        macBTLabel.alignment = .center
        macBTLabel.frame = NSRect(x: 50, y: 295, width: 500, height: 18)
        view.addSubview(macBTLabel)
        
        let separator1 = NSBox()
        separator1.boxType = .separator
        separator1.frame = NSRect(x: 70, y: 280, width: 460, height: 5)
        view.addSubview(separator1)
        
        let esp32Label = NSTextField(labelWithString: "ESP32 Bluetooth Address:")
        esp32Label.font = NSFont.boldSystemFont(ofSize: 13)
        esp32Label.textColor = .systemOrange
        esp32Label.alignment = .center
        esp32Label.frame = NSRect(x: 50, y: 250, width: 500, height: 20)
        view.addSubview(esp32Label)
        
        esp32MACField = NSTextField()
        esp32MACField.placeholderString = "30:AE:A4:12:34:56"
        esp32MACField.alignment = .center
        esp32MACField.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        esp32MACField.frame = NSRect(x: 200, y: 220, width: 200, height: 24)
        view.addSubview(esp32MACField)
        
        let customLabel = NSTextField(labelWithString: "Other Custom Address:")
        customLabel.font = NSFont.systemFont(ofSize: 12)
        customLabel.textColor = .secondaryLabelColor
        customLabel.alignment = .center
        customLabel.frame = NSRect(x: 50, y: 185, width: 500, height: 18)
        view.addSubview(customLabel)
        
        customMACField = NSTextField()
        customMACField.placeholderString = "AA:BB:CC:DD:EE:FF"
        customMACField.alignment = .center
        customMACField.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        customMACField.frame = NSRect(x: 200, y: 155, width: 200, height: 24)
        view.addSubview(customMACField)
        
        let separator2 = NSBox()
        separator2.boxType = .separator
        separator2.frame = NSRect(x: 70, y: 140, width: 460, height: 5)
        view.addSubview(separator2)
        
        let readInfoButton = NSButton()
        readInfoButton.title = "Read Controller Info"
        readInfoButton.bezelStyle = .rounded
        readInfoButton.frame = NSRect(x: 200, y: 100, width: 200, height: 32)
        readInfoButton.target = self
        readInfoButton.action = #selector(readControllerInfo)
        view.addSubview(readInfoButton)
        
        let pairToMacButton = NSButton()
        pairToMacButton.title = "Pair to This Mac"
        pairToMacButton.bezelStyle = .rounded
        pairToMacButton.frame = NSRect(x: 200, y: 65, width: 200, height: 32)
        pairToMacButton.target = self
        pairToMacButton.action = #selector(pairToThisMac)
        view.addSubview(pairToMacButton)
        
        let pairToESP32Button = NSButton()
        pairToESP32Button.title = "Pair to ESP32"
        pairToESP32Button.bezelStyle = .rounded
        pairToESP32Button.keyEquivalent = "\r"
        pairToESP32Button.frame = NSRect(x: 100, y: 20, width: 180, height: 38)
        pairToESP32Button.target = self
        pairToESP32Button.action = #selector(pairToESP32)
        view.addSubview(pairToESP32Button)
        
        let pairCustomButton = NSButton()
        pairCustomButton.title = "Pair to Custom..."
        pairCustomButton.bezelStyle = .rounded
        pairCustomButton.frame = NSRect(x: 320, y: 20, width: 180, height: 38)
        pairCustomButton.target = self
        pairCustomButton.action = #selector(pairToCustomAddress)
        view.addSubview(pairCustomButton)
        
        statusLabel = NSTextField(labelWithString: "")
        statusLabel.font = NSFont.systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .center
        statusLabel.frame = NSRect(x: 50, y: 2, width: 500, height: 15)
        view.addSubview(statusLabel)
        
        if let macBT = manager.getMacBluetoothAddress() {
            esp32MACField.stringValue = macBT
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.readControllerInfo()
        }
    }
    
    @objc func readControllerInfo() {
        controllerTypeLabel.stringValue = "Controller: Detecting..."
        controllerTypeLabel.textColor = .secondaryLabelColor
        controllerMACLabel.stringValue = "Controller MAC: Detecting..."
        currentMasterLabel.stringValue = "Paired to: Detecting..."
        statusLabel.stringValue = "Scanning USB devices..."
        
        guard let result = manager.findAnyController() else {
            controllerTypeLabel.stringValue = "Controller: Not detected"
            controllerTypeLabel.textColor = .systemRed
            controllerMACLabel.stringValue = "Controller MAC: Not detected"
            currentMasterLabel.stringValue = "Paired to: Not detected"
            statusLabel.stringValue = "⚠️ No supported controller found - please connect via USB"
            return
        }
        
        let device = result.device
        let profile = result.profile
        
        controllerTypeLabel.stringValue = "Controller: \(profile.name)"
        controllerTypeLabel.textColor = .systemGreen
        
        if let controllerMAC = manager.readControllerMAC(from: device, profile: profile) {
            controllerMACLabel.stringValue = "Controller MAC: \(controllerMAC)"
        } else {
            controllerMACLabel.stringValue = "Controller MAC: Failed to read"
        }
        
        if let masterMAC = manager.readMasterMAC(from: device, profile: profile) {
            currentMasterLabel.stringValue = "Paired to: \(masterMAC)"
            statusLabel.stringValue = "✓ Controller info read successfully"
        } else {
            currentMasterLabel.stringValue = "Paired to: Failed to read"
            statusLabel.stringValue = "⚠️ Partial read - controller detected but pairing info unavailable"
        }
        
        IOObjectRelease(device)
    }
    
    @objc func pairToThisMac() {
        guard let macBTAddress = manager.getMacBluetoothAddress() else {
            showAlert(title: "Error", message: "Unable to detect this Mac's Bluetooth address.\n\nEnsure Bluetooth is enabled in System Settings.")
            return
        }
        
        guard let result = manager.findAnyController() else {
            showAlert(title: "Error", message: "No controller found.\n\nPlease connect it via USB cable.")
            return
        }
        
        let alert = NSAlert()
        alert.messageText = "Pair Controller to This Mac?"
        alert.informativeText = "This will pair the \(result.profile.name) to:\n\n\(macBTAddress)\n\nAfter pairing, disconnect USB and press the PS button."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Pair Now")
        alert.addButton(withTitle: "Cancel")
        
        let response = alert.runModal()
        
        if response == .alertFirstButtonReturn {
            if manager.writeMasterMAC(macBTAddress, to: result.device, profile: result.profile) {
                statusLabel.stringValue = "✓ Successfully paired to this Mac!"
                showAlert(title: "Success!", message: "Controller paired to this Mac!\n\n1. Disconnect USB cable\n2. Press PS button\n3. Controller should connect wirelessly")
                
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.readControllerInfo()
                }
            } else {
                statusLabel.stringValue = "✗ Failed to pair"
                showAlert(title: "Error", message: "Failed to write pairing address.\n\nThis controller may not support pairing modification.")
            }
        }
        
        IOObjectRelease(result.device)
    }
    
    @objc func pairToESP32() {
        let esp32MAC = esp32MACField.stringValue.trimmingCharacters(in: .whitespaces).uppercased()
        
        let macPattern = "^([0-9A-Fa-f]{2}:){5}([0-9A-Fa-f]{2})$"
        let regex = try? NSRegularExpression(pattern: macPattern)
        let range = NSRange(location: 0, length: esp32MAC.utf16.count)
        
        guard regex?.firstMatch(in: esp32MAC, options: [], range: range) != nil else {
            showAlert(title: "Invalid Format", message: "Please enter your ESP32's Bluetooth address.\n\nFormat: XX:XX:XX:XX:XX:XX\nExample: 30:AE:A4:12:34:56\n\nFind it in your Arduino sketch or serial output.")
            return
        }
        
        guard let result = manager.findAnyController() else {
            showAlert(title: "Error", message: "No controller found.\n\nPlease connect it via USB cable.")
            return
        }
        
        let alert = NSAlert()
        alert.messageText = "Pair Controller to ESP32?"
        alert.informativeText = "This will pair the \(result.profile.name) to your ESP32:\n\n\(esp32MAC)\n\nMake sure this matches your ESP32's Bluetooth MAC address in your sketch!"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Pair to ESP32")
        alert.addButton(withTitle: "Cancel")
        
        let response = alert.runModal()
        
        if response == .alertFirstButtonReturn {
            if manager.writeMasterMAC(esp32MAC, to: result.device, profile: result.profile) {
                statusLabel.stringValue = "✓ Paired to ESP32!"
                showAlert(title: "Success!", message: "Controller paired to ESP32: \(esp32MAC)\n\nFor your RC car:\n1. Disconnect USB from Mac\n2. Power on ESP32\n3. Press PS button on controller\n4. Controller should connect to ESP32")
                
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.readControllerInfo()
                }
            } else {
                statusLabel.stringValue = "✗ Failed to pair"
                showAlert(title: "Error", message: "Failed to write pairing address.\n\nThis controller may not support pairing modification.")
            }
        }
        
        IOObjectRelease(result.device)
    }
    
    @objc func pairToCustomAddress() {
        let customMAC = customMACField.stringValue.trimmingCharacters(in: .whitespaces).uppercased()
        
        let macPattern = "^([0-9A-Fa-f]{2}:){5}([0-9A-Fa-f]{2})$"
        let regex = try? NSRegularExpression(pattern: macPattern)
        let range = NSRange(location: 0, length: customMAC.utf16.count)
        
        guard regex?.firstMatch(in: customMAC, options: [], range: range) != nil else {
            showAlert(title: "Invalid Format", message: "Please enter a valid Bluetooth address.\n\nFormat: XX:XX:XX:XX:XX:XX")
            return
        }
        
        guard let result = manager.findAnyController() else {
            showAlert(title: "Error", message: "No controller found.\n\nPlease connect it via USB cable.")
            return
        }
        
        let alert = NSAlert()
        alert.messageText = "Pair to Custom Address?"
        alert.informativeText = "This will pair the controller to:\n\n\(customMAC)"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Pair Now")
        alert.addButton(withTitle: "Cancel")
        
        let response = alert.runModal()
        
        if response == .alertFirstButtonReturn {
            if manager.writeMasterMAC(customMAC, to: result.device, profile: result.profile) {
                statusLabel.stringValue = "✓ Paired to custom address!"
                showAlert(title: "Success!", message: "Controller paired to: \(customMAC)")
                
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.readControllerInfo()
                }
            } else {
                statusLabel.stringValue = "✗ Failed to pair"
                showAlert(title: "Error", message: "Failed to write pairing address.")
            }
        }
        
        IOObjectRelease(result.device)
    }
    
    func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        
        let viewController = ViewController()
        
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        
        window.title = "PlayStation Controller Pairing Tool"
        window.contentViewController = viewController
        window.center()
        window.makeKeyAndOrderFront(nil)
        
        NSApp.activate(ignoringOtherApps: true)
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

       func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {

           return true

       }
}

// Manual app launch
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
