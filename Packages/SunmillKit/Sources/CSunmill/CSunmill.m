#import "CSunmill.h"

const uint32_t SunVirtualVendor = 0x4C57;  // marks a screen as one of ours

@interface NSObject (SunVirtualDisplay)
- (instancetype)initWithDescriptor:(id)descriptor;
- (instancetype)initWithWidth:(NSUInteger)w height:(NSUInteger)h refreshRate:(double)hz;
- (BOOL)applySettings:(id)settings;
@end

@implementation SunVirtualScreen {
  id _display;
}

+ (BOOL)isSupported {
  return NSClassFromString(@"CGVirtualDisplay") && NSClassFromString(@"CGVirtualDisplayDescriptor") &&
         NSClassFromString(@"CGVirtualDisplaySettings") && NSClassFromString(@"CGVirtualDisplayMode") &&
         [NSClassFromString(@"CGVirtualDisplay") instancesRespondToSelector:@selector(applySettings:)];
}

+ (instancetype)screenNamed:(NSString *)name width:(uint32_t)width height:(uint32_t)height sharp:(BOOL)sharp
                    refresh:(double)refresh millimeters:(CGSize)mm product:(uint32_t)product serial:(uint32_t)serial {
  if (![self isSupported]) return nil;
  @try {
    uint32_t k = sharp ? 2 : 1;
    id d = [[NSClassFromString(@"CGVirtualDisplayDescriptor") alloc] init];
    [d setValue:name forKey:@"name"];
    [d setValue:@(SunVirtualVendor) forKey:@"vendorID"];
    [d setValue:@(product) forKey:@"productID"];
    [d setValue:@(serial) forKey:@"serialNum"];
    [d setValue:@(width * k) forKey:@"maxPixelsWide"];
    [d setValue:@(height * k) forKey:@"maxPixelsHigh"];
    [d setValue:[NSValue valueWithSize:NSMakeSize(mm.width, mm.height)] forKey:@"sizeInMillimeters"];
    id display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    if (!display) return nil;
    Class Mode = NSClassFromString(@"CGVirtualDisplayMode");
    // Both the drawn size and the half size must be declared, or the sharp variant is listed but never applies.
    NSMutableArray *modes = [NSMutableArray arrayWithObject:[[Mode alloc] initWithWidth:width * k height:height * k refreshRate:refresh]];
    if (sharp) [modes addObject:[[Mode alloc] initWithWidth:width height:height refreshRate:refresh]];
    id s = [[NSClassFromString(@"CGVirtualDisplaySettings") alloc] init];
    [s setValue:@(sharp ? 1 : 0) forKey:@"hiDPI"];
    [s setValue:modes forKey:@"modes"];
    if (![display applySettings:s]) return nil;
    SunVirtualScreen *me = [[self alloc] init];
    me->_display = display;
    me->_displayID = [[display valueForKey:@"displayID"] unsignedIntValue];
    return me->_displayID ? me : nil;
  } @catch (NSException *e) {
    NSLog(@"Sunmill: virtual screen refused: %@", e.reason);
    return nil;
  }
}
@end
