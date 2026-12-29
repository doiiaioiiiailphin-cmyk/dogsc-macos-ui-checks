// External test harness. Give unchanged views a real main bundle with upstream strings.
#import <AppKit/AppKit.h>
#import <XCTest/XCTest.h>
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) return 64;
        NSBundle *main = NSBundle.mainBundle;
        NSURL *url = [main URLForResource:@"zh-Hans" withExtension:@"lproj"];
        NSBundle *zh = url ? [NSBundle bundleWithURL:url] : nil;
        NSString *sample = [zh localizedStringForKey:@"开关状态 · 关闭" value:nil table:nil];
        if (![sample isEqual:@"关闭"]) return 65;
        NSBundle *bundle = [NSBundle bundleWithPath:[NSString stringWithUTF8String:argv[1]]];
        NSError *error = nil;
        if (![bundle loadAndReturnError:&error]) { NSLog(@"Unavailable bundle %@",error); return 66; }
        NSString *name = [@"DogSCAppTests." stringByAppendingString:[NSString stringWithUTF8String:argv[2]]];
        Class c = NSClassFromString(name);
        if (!c || ![c isSubclassOfClass:XCTestCase.class]) return 67;
        XCTestSuite *suite = [XCTestSuite testSuiteForTestCaseClass:c];
        if (suite.testCaseCount < 1) return 68;
        [suite run];
        XCTestRun *result = suite.testRun;
        NSLog(@"Localised host finished %@: %lu tests", name, (unsigned long)result.executionCount);
        return (result.executionCount > 0 && result.hasSucceeded) ? 0 : 69;
    }
}
