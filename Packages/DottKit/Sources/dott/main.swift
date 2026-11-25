import DottBridge
import Foundation

// Everything but reading the process's arguments and environment lives in
// DottBridge, where the tests can reach it.
exit(DottCLI.main(arguments: CommandLine.arguments, environment: ProcessInfo.processInfo.environment))
