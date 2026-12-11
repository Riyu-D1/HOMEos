import Foundation
import HomeCoreCLI

let exitCode = await HomeCoreCLI().run(arguments: Array(CommandLine.arguments.dropFirst()))
exit(Int32(exitCode))
