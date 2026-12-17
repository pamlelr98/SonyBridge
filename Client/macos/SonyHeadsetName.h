#pragma once
#import <Foundation/Foundation.h>

// Automatic discovery must not treat arbitrary substrings such as XBOX or MULTI
// as Sony devices. Keep the more permissive legacy matcher for manual selection.
static inline BOOL SHCAutoConnectName(NSString *name) {
    if (!name.length) return NO;
    return [name rangeOfString:@"(^|[ (])(WH-|WF-|WI-|MDR-|XB[0-9]|LinkBuds|ULT WEAR)"
                       options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location != NSNotFound;
}
