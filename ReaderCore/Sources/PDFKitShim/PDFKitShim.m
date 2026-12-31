// Swift cannot catch an Objective-C exception, so this call is made from Objective-C.
#import "PDFKitShim.h"

NSAttributedString *FRAttributedString(PDFPage *page) {
    // Nothing but Apple's frames and this one may lie between the throw and the catch.
    @try {
        return page.attributedString;
    } @catch (NSException *exception) {
        return nil;
    }
}
