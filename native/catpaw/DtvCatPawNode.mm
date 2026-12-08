#import "DtvCatPawNode.h"
#import <NodeMobile/NodeMobile.h>
#include <stdlib.h>
#include <string.h>

@implementation DtvCatPawNode
+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  FlutterMethodChannel* channel = [FlutterMethodChannel methodChannelWithName:@"dtv/catpaw_node" binaryMessenger:[registrar messenger]];
  [registrar addMethodCallDelegate:[[DtvCatPawNode alloc] init] channel:channel];
}
- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
  if (![call.method isEqualToString:@"start"]) { result(FlutterMethodNotImplemented); return; }
  NSArray* args = [call.arguments isKindOfClass:[NSDictionary class]] ? call.arguments[@"args"] : nil;
  if (![args isKindOfClass:[NSArray class]] || args.count != 4) {
    result([FlutterError errorWithCode:@"arguments" message:@"Node.js 启动参数无效" details:nil]); return;
  }
  for (id value in args) if (![value isKindOfClass:[NSString class]]) {
    result([FlutterError errorWithCode:@"arguments" message:@"启动参数必须是字符串" details:nil]); return;
  }
  NSFileManager* files = [NSFileManager defaultManager];
  if (![files isReadableFileAtPath:args[0]]) {
    result([FlutterError errorWithCode:@"entrypoint" message:@"猫爪运行入口不可读" details:nil]);
    return;
  }
  static BOOL started = NO;
  @synchronized([DtvCatPawNode class]) {
    if (!started) {
      NSString* readyPath = args[2];
      BOOL isDirectory = NO;
      NSError* error = nil;
      if ([files fileExistsAtPath:readyPath isDirectory:&isDirectory] &&
          (isDirectory || ![files removeItemAtPath:readyPath error:&error])) {
        result([FlutterError errorWithCode:@"ready_file" message:@"无法清除猫爪运行状态" details:error.localizedDescription]);
        return;
      }
      started = YES;
      // Initialize the manager and its workers without JIT or embedded snapshots.
      // CatPaw installs Fetch backed by Node HTTP before it loads any source.
      NSArray* flags = @[@"node", @"--jitless", @"--no-node-snapshot", @"--no-experimental-fetch"];
      NSArray* values = [flags arrayByAddingObjectsFromArray:args];
      NSThread* thread = [[NSThread alloc] initWithBlock:^{
        size_t length = 0;
        for (NSString* value in values) length += [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1;
        char* storage = (char*)malloc(length);
        char** argv = (char**)calloc(values.count + 1, sizeof(char*));
        if (!storage || !argv) { free(storage); free(argv); return; }
        char* cursor = storage;
        for (NSUInteger index = 0; index < values.count; index++) {
          const char* text = [values[index] UTF8String];
          argv[index] = cursor;
          const size_t size = strlen(text) + 1;
          memcpy(cursor, text, size); cursor += size;
        }
        int status = node_start((int)values.count, argv);
        if (status != 0) NSLog(@"CatPaw Node exited with status %d", status);
        if (![files fileExistsAtPath:readyPath]) {
          NSString* message = [NSString stringWithFormat:@"Node.js 已退出（退出码 %d）", status];
          NSData* marker = [NSJSONSerialization dataWithJSONObject:@{@"error": message} options:0 error:nullptr];
          [marker writeToFile:readyPath options:NSDataWritingAtomic error:nullptr];
        }
        free(argv); free(storage);
      }];
      thread.name = @"DTV-CatPaw-Node";
      thread.stackSize = 8 * 1024 * 1024;
      [thread start];
    }
  }
  result(nil);
}
@end
