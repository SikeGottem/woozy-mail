// CLI entry point launching the WoozyMailBridge JSON-RPC 2.0 stdio daemon.
import Dispatch
import Foundation

let parsedOptions = BridgeCLIOptions.parse(CommandLine.arguments)
let doneSemaphore = DispatchSemaphore(value: 0)
Task {
    await runBridgeDaemon(options: parsedOptions)
    doneSemaphore.signal()
}
doneSemaphore.wait()
