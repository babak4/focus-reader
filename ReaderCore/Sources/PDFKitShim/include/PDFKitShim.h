// What Swift cannot do with PDFKit: catch the Objective-C exception it can raise.
#import <PDFKit/PDFKit.h>

/// `page.attributedString`, or nil where PDFKit raises while building it.
NSAttributedString *_Nullable FRAttributedString(PDFPage *_Nonnull page);
