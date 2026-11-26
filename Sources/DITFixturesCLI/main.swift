import Foundation
import DITFixtures

let args = CommandLine.arguments
guard args.count >= 3 else {
    fputs("Usage: dit-fixtures <make-a6700|make-pocket4> <rootDir>\n", stderr)
    exit(1)
}

let cmd = args[1]
let root = URL(fileURLWithPath: args[2], isDirectory: true)

do {
    switch cmd {
    case "make-a6700":
        try FixtureGenerator.makeA6700(at: root)
        print("Created A6700 fixture at \(root.path)")
    case "make-pocket4":
        try FixtureGenerator.makePocket4(at: root)
        print("Created Pocket4 fixture at \(root.path)")
    default:
        fputs("Unknown command: \(cmd)\n", stderr)
        exit(1)
    }
} catch {
    fputs("Error: \(error)\n", stderr)
    exit(1)
}
