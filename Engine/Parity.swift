import Foundation
import JavaScriptCore

let arguments = CommandLine.arguments
guard arguments.count == 3, let context = JSContext() else { exit(2) }
let bundle = try String(contentsOfFile: arguments[1], encoding: .utf8)
context.evaluateScript(bundle)
let svg = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
guard context.exception == nil,
      let bridge = context.objectForKeyedSubscript("svgOptimiser"),
      let result = bridge.invokeMethod("optimize", withArguments: [svg, arguments[2]]),
      context.exception == nil, result.isString, let output = result.toString()
else { exit(1) }
FileHandle.standardOutput.write(Data(output.utf8))
