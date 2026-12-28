#import "CSunmill.h"
#import <dlfcn.h>

typedef struct { int hour, minute; } SunTime;
typedef struct { BOOL active, enabled, sun; int mode; struct { SunTime from, to; } schedule; unsigned long long flags; BOOL available; } SunNightStatus;

@interface NSObject (SunSystem)
+ (BOOL)supportsBlueLightReduction;
- (BOOL)getBlueLightStatus:(SunNightStatus *)status;
- (BOOL)getStrength:(float *)strength;
- (BOOL)setStrength:(float)strength commit:(BOOL)commit;
- (BOOL)setEnabled:(BOOL)on;
- (BOOL)enabled;
- (BOOL)supported;
- (BOOL)available;
- (id)displayWithID:(int)display;
- (BOOL)hasHDRModes;
- (BOOL)preferHDRModes;
- (void)setPreferHDRModes:(BOOL)on;
- (BOOL)hasPresets;
- (NSArray *)presets;
- (id)activePreset;
- (BOOL)setActivePreset:(id)preset;
- (NSString *)presetName;
+ (NSArray *)displays;
- (unsigned int)displayId;
- (NSArray *)availableModes;
- (id)currentMode;
- (void)setCurrentMode:(id)mode;
- (NSString *)colorMode;
- (NSString *)hdrMode;
- (NSUInteger)bitDepth;
- (NSUInteger)width;
- (NSUInteger)height;
- (double)refreshRate;
- (BOOL)isVirtual;
@end

@implementation SunSystem
static Class find(const char *framework, NSString *name) {
  dlopen([NSString stringWithFormat:@"/System/Library/PrivateFrameworks/%s.framework/%s", framework, framework].UTF8String, RTLD_LAZY);
  return NSClassFromString(name);
}
/// Every method is looked up before it is called, so a macOS without one loses that feature and nothing else.
static BOOL has(id o, SEL s) { return [o respondsToSelector:s]; }
static BOOL made(Class c, NSArray<NSString *> *names) { if (!c) return NO; for (NSString *n in names) if (![c instancesRespondToSelector:NSSelectorFromString(n)]) return NO; return YES; }
static id night(void) { static id c; static dispatch_once_t t; dispatch_once(&t, ^{ c = [[find("CoreBrightness", @"CBBlueLightClient") alloc] init]; }); return c; }
static id tone(void) { static id c; static dispatch_once_t t; dispatch_once(&t, ^{ c = [[find("CoreBrightness", @"CBTrueToneClient") alloc] init]; }); return c; }

+ (BOOL)nightShiftSupported { return has(night(), @selector(getBlueLightStatus:)) && has(night(), @selector(setEnabled:)) && has(night(), @selector(supported)) && [night() supported]; }
+ (BOOL)nightShiftOn { SunNightStatus s = {0}; return [self nightShiftSupported] && [night() getBlueLightStatus:&s] && s.enabled; }
+ (void)setNightShift:(BOOL)on { if ([self nightShiftSupported]) [night() setEnabled:on]; }
+ (float)nightShiftStrength { float f = 0.5; if ([self nightShiftSupported] && has(night(), @selector(getStrength:))) [night() getStrength:&f]; return f; }
+ (void)setNightShiftStrength:(float)strength { if ([self nightShiftSupported] && has(night(), @selector(setStrength:commit:))) [night() setStrength:strength commit:YES]; }
+ (BOOL)trueToneAvailable { return has(tone(), @selector(available)) && has(tone(), @selector(supported)) && has(tone(), @selector(enabled)) && has(tone(), @selector(setEnabled:)) && [tone() supported] && [tone() available]; }
+ (BOOL)trueToneOn { return [self trueToneAvailable] && [tone() enabled]; }
+ (void)setTrueTone:(BOOL)on { if ([self trueToneAvailable]) [tone() setEnabled:on]; }

+ (BOOL)canTuneDisplays { return [find("MonitorPanel", @"MPDisplayMgr") instancesRespondToSelector:@selector(displayWithID:)]; }
static id panel(CGDirectDisplayID d) { return [SunSystem canTuneDisplays] ? [[[NSClassFromString(@"MPDisplayMgr") alloc] init] displayWithID:(int)d] : nil; }
+ (BOOL)hasHDR:(CGDirectDisplayID)d { id p = panel(d); return [p respondsToSelector:@selector(hasHDRModes)] && [p hasHDRModes]; }
+ (BOOL)hdrOn:(CGDirectDisplayID)d { id p = panel(d); return has(p, @selector(preferHDRModes)) && [p preferHDRModes]; }
+ (void)setHDR:(CGDirectDisplayID)d on:(BOOL)on { id p = panel(d); if (has(p, @selector(setPreferHDRModes:)) && has(p, @selector(hasHDRModes)) && [p hasHDRModes]) [p setPreferHDRModes:on]; }
+ (NSArray<NSString *> *)presets:(CGDirectDisplayID)d {
  id p = panel(d); if (!has(p, @selector(presets)) || !has(p, @selector(hasPresets)) || ![p hasPresets]) return @[];
  NSMutableArray *a = [NSMutableArray array]; for (id x in [p presets]) [a addObject:(has(x, @selector(presetName)) ? [x presetName] : nil) ?: @""]; return a;
}
+ (NSInteger)activePreset:(CGDirectDisplayID)d { id p = panel(d); if (!has(p, @selector(activePreset)) || !has(p, @selector(presets)) || !has(p, @selector(hasPresets)) || ![p hasPresets]) return -1; NSUInteger i = [[p presets] indexOfObject:[p activePreset]]; return i == NSNotFound ? -1 : (NSInteger)i; }
+ (BOOL)setPreset:(CGDirectDisplayID)d index:(NSInteger)i { id p = panel(d); if (!has(p, @selector(setActivePreset:)) || !has(p, @selector(presets))) return NO; NSArray *all = [p presets]; return i >= 0 && i < (NSInteger)all.count && [p setActivePreset:all[i]]; }

+ (BOOL)canListColorModes { Class c = NSClassFromString(@"CADisplay"), m = NSClassFromString(@"CADisplayMode"); return [c respondsToSelector:@selector(displays)] && made(c, @[@"displayId", @"currentMode", @"availableModes", @"setCurrentMode:"]) && made(m, @[@"colorMode", @"hdrMode", @"bitDepth", @"width", @"height", @"refreshRate", @"isVirtual"]); }
static id surface(CGDirectDisplayID d) { if (![SunSystem canListColorModes]) return nil; for (id x in [NSClassFromString(@"CADisplay") displays]) if ([x displayId] == d) return x; return nil; }
static BOOL same(id a, id b) { return [a width] == [b width] && [a height] == [b height] && fabs([a refreshRate] - [b refreshRate]) < 0.05 && [a isVirtual] == [b isVirtual]; }
static NSString *key(id m) { return [NSString stringWithFormat:@"%@ %@ %lu", [m colorMode], [m hdrMode], (unsigned long)[m bitDepth]]; }
+ (NSArray<NSDictionary<NSString *, id> *> *)colorModes:(CGDirectDisplayID)d {
  id s = surface(d), now = [s currentMode]; if (!now || [now width] == 0) return @[];
  NSMutableArray *out = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set]; NSInteger i = 0;
  for (id m in [s availableModes]) {
    if (same(m, now) && ![seen containsObject:key(m)]) { [seen addObject:key(m)]; [out addObject:@{@"index": @(i), @"color": [m colorMode] ?: @"", @"hdr": [m hdrMode] ?: @"SDR", @"bits": @([m bitDepth]), @"current": @([key(m) isEqual:key(now)])}]; }
    i++;
  }
  return out;
}
+ (BOOL)setColorMode:(CGDirectDisplayID)d index:(NSInteger)i {
  id s = surface(d); NSArray *all = [s availableModes]; if (i < 0 || i >= (NSInteger)all.count) return NO;
  id want = all[i];
  @try { [s setCurrentMode:want]; } @catch (NSException *e) { return NO; }
  for (int n = 0; n < 40; n++) { if ([key([surface(d) currentMode]) isEqual:key(want)]) return YES; usleep(50000); }
  return NO;
}
@end
