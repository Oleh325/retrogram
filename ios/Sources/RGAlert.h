// A plain alert with an OK button (1.18.2: written out some 50 times).

#import <UIKit/UIKit.h>
#import "RGLang.h"

static inline void RGAlert(NSString *title, NSString *message) {
    [[[UIAlertView alloc] initWithTitle:title message:message delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
}
