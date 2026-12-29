// Run an external XCTest suite with the original app localization bundles.
import AppKit
import XCTest
import Foundation
let args = CommandLine.arguments
guard args.count == 3 else { exit(64) }
guard let zhURL = Bundle.main.url(forResource:"zh-Hans", withExtension:"lproj"),
      let zh = Bundle(url:zhURL),
      zh.localizedString(forKey:"开关状态 · 关闭",value:nil,table:nil) == "关闭"
else { print("No localized resources"); exit(65) }
guard let bundle = Bundle(path:args[1]) else { print("Unavailable bundle"); exit(66) }
try bundle.loadAndReturnError()
let name = "DogSCAppTests." + args[2]
guard let testClass = NSClassFromString(name) as? XCTestCase.Type else { print("No class " + name); exit(67) }
let suite = XCTestSuite(forTestCaseClass:testClass)
guard suite.testCaseCount > 0 else { print("No test cases"); exit(68) }
suite.run()
guard let result = suite.testRun, result.executionCount > 0, result.hasSucceeded else {
    print("Test runner reported a failure")
    exit(69)
}
print("Localized app test complete",name,result.executionCount)
