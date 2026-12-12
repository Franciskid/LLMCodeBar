import Foundation
import Security

// Each access to the file-based login keychain leaks a VM copy of the keychain
// database inside Security.framework. Refreshes read the app's own vault items, so
// they must be served from memory after the first read and only written on change.

func vmAllocateRegions() -> Int {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/vmmap")
    process.arguments = ["-summary", "\(getpid())"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try! process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    for line in String(decoding: data, as: UTF8.self).split(separator: "\n") where line.hasPrefix("VM_ALLOCATE ") {
        return Int(line.split(separator: " ").last ?? "") ?? 0
    }
    return 0
}

let service = "LLMCodeBar Test Vault \(UUID().uuidString)"
let account = "refresh"
let token = Data("token-\(UUID().uuidString)".utf8)

KeychainStore.write(token, service: service, account: account)
precondition(KeychainStore.read(service: service, account: account) == token, "Vault must return what was written")

let start = vmAllocateRegions()
for _ in 0..<300 {
    autoreleasepool {
        _ = KeychainStore.read(service: service, account: account)
        KeychainStore.write(token, service: service, account: account)
        _ = KeychainStore.read(service: service, account: "missing")
    }
}
let growth = vmAllocateRegions() - start

let rotated = Data("rotated-\(UUID().uuidString)".utf8)
KeychainStore.write(rotated, service: service, account: account)
precondition(KeychainStore.read(service: service, account: account) == rotated, "A changed value must be stored")
KeychainStore.delete(service: service, account: account)
precondition(KeychainStore.read(service: service, account: account) == nil, "A deleted value must read as missing")

print("After 300 refresh-style vault reads and writes: \(growth) new VM regions")
precondition(growth <= 3, "Vault reads must not reach the keychain on every refresh")
