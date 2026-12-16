#import "TweakHeader.h"
#import <YouTubeHeader/_ASDisplayView.h>
#import <YouTubeHeader/ASDimension.h>
#import <YouTubeHeader/ASDisplayNode.h>
#import <YouTubeHeader/ASEditableTextNode.h>
#import <YouTubeHeader/ASLayout.h>
#import <YouTubeHeader/ASTextNode.h>
#import <YouTubeHeader/ELMCommandResolverProxy.h>
#import <YouTubeHeader/ELMComponent.h>
#import <YouTubeHeader/ELMEditableTextNode.h>
#import <YouTubeHeader/ELMElement.h>
#import <YouTubeHeader/ELMImageNode.h>
#import <YouTubeHeader/ELMNodeController.h>
#import <YouTubeHeader/GPBUnknownFields.h>
#import <YouTubeHeader/QTMIcon.h>
#import <YouTubeHeader/YTElementsCellController.h>
#import <YouTubeHeader/YTIElementRenderer.h>
#import <YouTubeHeader/YTIIcon.h>
#import <YouTubeHeader/YTInMemoryEntityStoreV2.h>
#import <YouTubeHeader/YTUnknownEntityModel.h>
#import <objc/runtime.h>

static const int32_t kYTLCommentMenuCommandField = 10;
static const int32_t kYTLSerialCommandField = 170382688;
static const int32_t kYTLSerialCommandsField = 1;
static const int32_t kYTLShowActionSheetCommandField = 278463287;
static const void *kYTLArmedKey = &kYTLArmedKey;

static YTInMemoryEntityStoreV2 *(*InjectYTInMemoryEntityStore)(void);

@interface YTLCommentOverflowTapTarget : NSObject
- (void)handleTap:(UITapGestureRecognizer *)gesture;
@end

static GPBMessage *ytl_parse(NSData *data) {
    return data.length ? [%c(GPBMessage) parseFromData:data error:nil] : nil;
}

static void ytl_forEachLengthDelimited(GPBMessage *message, void (^block)(int32_t number, NSData *data)) {
    if (!message)
        return;
    if ([message respondsToSelector:@selector(unknownFields)]) {
        for (GPBUnknownField *field in message.unknownFields.sortedFields) {
            for (NSData *data in field.lengthDelimitedList)
                block(field.number, data);
        }
        return;
    }
    for (GPBUnknownField *field in [[%c(GPBUnknownFields) alloc] initFromMessage:message]) {
        if (field.type == GPBUnknownFieldTypeLengthDelimited)
            block(field.number, field.lengthDelimited);
    }
}

static NSData *ytl_fieldData(GPBMessage *message, int32_t fieldNumber) {
    __block NSData *found = nil;
    ytl_forEachLengthDelimited(message, ^(int32_t number, NSData *data) {
        if (!found && number == fieldNumber)
            found = data;
    });
    return found;
}

// The menu command runs an unsupported InnerTube command before ShowActionSheet, so only the latter is used
static NSData *ytl_sheetCommandForEntityKey(NSString *key) {
    YTUnknownEntityModel *entity = [InjectYTInMemoryEntityStore() entityForKey:key error:nil];
    if (![entity isKindOfClass:%c(YTUnknownEntityModel)])
        return nil;
    NSData *menuCommand = ytl_fieldData(ytl_parse(entity.data), kYTLCommentMenuCommandField);
    NSData *serialCommand = ytl_fieldData(ytl_parse(menuCommand), kYTLSerialCommandField);
    __block NSData *sheetCommand = nil;
    ytl_forEachLengthDelimited(ytl_parse(serialCommand), ^(int32_t number, NSData *command) {
        if (!sheetCommand && number == kYTLSerialCommandsField && ytl_fieldData(ytl_parse(command), kYTLShowActionSheetCommandField))
            sheetCommand = command;
    });
    return sheetCommand;
}

static NSData *ytl_findSheetCommand(NSData *data) {
    NSString *string = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    NSString *decoded = string.stringByRemovingPercentEncoding;
    if (decoded && [[NSData alloc] initWithBase64EncodedString:decoded options:0])
        return ytl_sheetCommandForEntityKey(string);
    __block NSData *command = nil;
    ytl_forEachLengthDelimited(ytl_parse(data), ^(int32_t number, NSData *blob) {
        if (!command)
            command = ytl_findSheetCommand(blob);
    });
    return command;
}

static ELMNodeController *ytl_nodeControllerForView(UIView *view) {
    for (; view; view = view.superview) {
        if (![view isKindOfClass:%c(_ASDisplayView)])
            continue;
        id controller = [((_ASDisplayView *)view).keepalive_node controller];
        if ([controller isKindOfClass:%c(ELMNodeController)])
            return controller;
    }
    return nil;
}

static NSData *ytl_elementDataForController(ELMNodeController *controller) {
    for (id responder = controller.context.parentResponder; responder; responder = [responder respondsToSelector:@selector(parentResponder)] ? [responder parentResponder] : nil) {
        if ([responder isKindOfClass:%c(YTElementsCellController)]) {
            id entry = [(YTElementsCellController *)responder elementEntry];
            return [entry isKindOfClass:%c(YTIElementRenderer)] ? ((YTIElementRenderer *)entry).elementData : nil;
        }
    }
    return nil;
}

static BOOL ytl_isCommentOverflow(ELMNodeController *controller) {
    ELMComponent *component = controller.owningComponent;
    if (![component respondsToSelector:@selector(templateURI)] || ![component.templateURI hasPrefix:@"overflow_button.eml"])
        return NO;
    for (id parent = controller.parent; [parent isKindOfClass:%c(ELMNodeController)]; parent = ((ELMNodeController *)parent).parent) {
        ELMComponent *parentComponent = ((ELMNodeController *)parent).owningComponent;
        if ([parentComponent respondsToSelector:@selector(templateURI)] && [parentComponent.templateURI hasPrefix:@"comment.eml"])
            return YES;
    }
    return NO;
}

@implementation YTLCommentOverflowTapTarget

- (void)handleTap:(UITapGestureRecognizer *)gesture {
    ELMNodeController *controller = ytl_nodeControllerForView(gesture.view);
    NSData *command = ytl_findSheetCommand(ytl_elementDataForController(controller));
    if (!command)
        return;
    ELMCommandContext *commandContext = [[%c(ELMCommandContext) alloc] initWithContext:controller.context senderState:nil sender:controller recognizer:gesture];
    [[[%c(ELMCommandResolverProxy) alloc] initWithCommandContext:commandContext] resolve:command];
}

@end

%group CommentOverflow

%hook ELMNodeController

- (void)nodeDidLoad {
    %orig;
    if (!ytl_isCommentOverflow(self) || UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPhone)
        return;
    UIView *view = self.node.view;
    if (objc_getAssociatedObject(view, kYTLArmedKey))
        return;
    objc_setAssociatedObject(view, kYTLArmedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    view.userInteractionEnabled = YES;
    static YTLCommentOverflowTapTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        target = [YTLCommentOverflowTapTarget new];
    });
    [view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:target action:@selector(handleTap:)]];
}

%end

%end

static const CGFloat kYTLCommentIconSide = 18;
static const CGFloat kYTLCommentActionSide = 48;
static const CGFloat kYTLHeartSide = 13;
static const NSInteger kYTLCommentIconTag = 0x79746369;
static const NSInteger kYTLChevronTag = 0x79746368;
static NSString *const kYTLRecolorKey = @"ytlRecolored";

static const void *kYTLTemplateURIKey = &kYTLTemplateURIKey;

static NSString *ytlURIFromDescription(NSString *description) {
    NSRange marker;
    NSRange end;
    NSUInteger from = 0;
    if (!description.length)
        return nil;
    marker = [description rangeOfString:@" URI: "];
    if (marker.location == NSNotFound)
        return nil;
    from = NSMaxRange(marker);
    end = [description rangeOfString:@" _weakInstance:" options:0 range:NSMakeRange(from, description.length - from)];
    if (end.location == NSNotFound || end.location <= from)
        return nil;
    return [description substringWithRange:NSMakeRange(from, end.location - from)];
}

static NSString *ytlComponentTemplateURI(ELMComponent *component) {
    NSString *uri = nil;
    if (!component)
        return nil;
    uri = objc_getAssociatedObject(component, kYTLTemplateURIKey);
    if (uri)
        return uri.length ? uri : nil;
    if ([component respondsToSelector:@selector(templateURI)])
        uri = component.templateURI;
    if (!uri.length)
        uri = ytlURIFromDescription(component.description);
    objc_setAssociatedObject(component, kYTLTemplateURIKey, uri ?: @"", OBJC_ASSOCIATION_COPY_NONATOMIC);
    return uri.length ? uri : nil;
}

static NSString *ytlNodeKey(ASDisplayNode *node) {
    id controller = [node controller];
    NSString *key = nil;
    ELMComponent *component = nil;
    if (![controller isKindOfClass:%c(ELMNodeController)])
        return nil;
    key = [(ELMNodeController *)controller key];
    if (key.length)
        return key;
    component = [(ELMNodeController *)controller owningComponent];
    if ([component respondsToSelector:@selector(key)])
        key = component.key;
    return key.length ? key : nil;
}

static NSString *ytlTemplateURI(ASDisplayNode *node) {
    id controller = [node controller];
    if ([controller isKindOfClass:%c(ELMNodeController)])
        return ytlComponentTemplateURI([(ELMNodeController *)controller owningComponent]);
    return nil;
}

static int ytlCommentActionKind(NSString *key, NSString *identifier) {
    if ([key isEqualToString:@"like-button"] || [key isEqualToString:@"comment-like-button"] || [identifier isEqualToString:@"id.ui.comments.like.button"] || [identifier isEqualToString:@"comment-like-button"])
        return 1;
    if ([key isEqualToString:@"dislike-button"] || [identifier isEqualToString:@"id.ui.comments.dislike.button"])
        return 2;
    if ([key isEqualToString:@"comment-reply-button"] || [key isEqualToString:@"reply-button"] || [identifier isEqualToString:@"id.ui.comments.reply.button"])
        return 3;
    if ([key isEqualToString:@"heart-button"] || [key isEqualToString:@"comment-heart-button"] || [identifier isEqualToString:@"id.ui.comments.heart.button"])
        return 4;
    return 0;
}

static int ytlCommentActionKindForNode(ASDisplayNode *node) {
    return ytlCommentActionKind(ytlNodeKey(node), node.accessibilityIdentifier);
}

static BOOL ytlIsComponentRoot(ASDisplayNode *node, NSString *prefix) {
    NSString *uri = ytlTemplateURI(node);
    if (![uri hasPrefix:prefix])
        return NO;
    id controller = [node controller];
    id parent = [controller isKindOfClass:%c(ELMNodeController)] ? [(ELMNodeController *)controller parent] : nil;
    if ([parent isKindOfClass:%c(ELMNodeController)] && [ytlComponentTemplateURI([(ELMNodeController *)parent owningComponent]) hasPrefix:prefix])
        return NO;
    return YES;
}

static BOOL ytlIsComposerNode(ASDisplayNode *node) {
    for (ASDisplayNode *cursor = node; cursor; cursor = cursor.supernode) {
        NSString *uri = ytlTemplateURI(cursor);
        if ([uri hasPrefix:@"composer_input.eml"] || [uri hasPrefix:@"comment_composer.eml"])
            return YES;
        if ([cursor.accessibilityIdentifier hasPrefix:@"id.elements.components.comment_composer"])
            return YES;
    }
    return NO;
}

static UIColor *ytlIconColor(UIView *view) {
    if (@available(iOS 13.0, *)) {
        if (view.traitCollection.userInterfaceStyle == UIUserInterfaceStyleLight)
            return [UIColor blackColor];
    }
    return [UIColor whiteColor];
}

static UIColor *ytlResolvedTextColor(UIView *view, BOOL secondary) {
    if (@available(iOS 13.0, *)) {
        UIUserInterfaceStyle style = view.traitCollection.userInterfaceStyle;
        if (style == UIUserInterfaceStyleUnspecified && view.window)
            style = view.window.traitCollection.userInterfaceStyle;
        if (style == UIUserInterfaceStyleUnspecified)
            return nil;
        CGFloat white = style == UIUserInterfaceStyleLight ? 0 : 1;
        return [UIColor colorWithWhite:white alpha:secondary ? 0.6 : 1];
    }
    return nil;
}

static BOOL ytlColorIsNearBlack(UIColor *color) {
    if (!color)
        return YES;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([color getRed:&r green:&g blue:&b alpha:&a])
        return r < 0.15 && g < 0.15 && b < 0.15 && a > 0.5;
    CGFloat white = 0;
    if ([color getWhite:&white alpha:&a])
        return white < 0.15 && a > 0.5;
    return NO;
}

static NSAttributedString *ytlRecolorIfBlack(NSAttributedString *text, UIColor *color) {
    if (!text.length || !color)
        return text;
    if ([text attribute:kYTLRecolorKey atIndex:0 effectiveRange:NULL])
        return text;
    __block BOOL needs = NO;
    [text enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(id value, NSRange range, BOOL *stop) {
        if (![value isKindOfClass:[UIColor class]] || ytlColorIsNearBlack(value)) {
            needs = YES;
            *stop = YES;
        }
    }];
    if (!needs)
        return text;
    NSMutableAttributedString *copy = [text mutableCopy];
    [copy addAttribute:NSForegroundColorAttributeName value:color range:NSMakeRange(0, copy.length)];
    [copy addAttribute:kYTLRecolorKey value:@YES range:NSMakeRange(0, 1)];
    return copy;
}

static UIImage *ytlCommentActionImage(int kind, UIColor *color) {
    if (kind == 2)
        return [ytlIcon(YT_DISLIKE) iconImageWithColor:color];
    if (kind == 3) {
        UIImage *image = [ytlIcon(YT_REELS_COMMENT) iconImageWithColor:color];
        if (!image)
            image = [%c(QTMIcon) imageWithName:@"ic_reply" color:color];
        return image;
    }
    return [ytlIcon(YT_LIKE) iconImageWithColor:color];
}

static void ytlNoteHeartAnchor(CGRect frame, CGRect *best, CGFloat *bestArea) {
    CGFloat width = frame.size.width;
    CGFloat height = frame.size.height;
    CGFloat area;
    if (width < 12 || height < 12 || width > 40 || height > 40 || fabs(width - height) > 8)
        return;
    area = width * height;
    if (area <= *bestArea)
        return;
    *bestArea = area;
    *best = frame;
}

static void ytlWalkHeartViews(UIView *view, UIView *root, CGRect *best, CGFloat *bestArea) {
    for (UIView *subview in view.subviews) {
        if (subview.tag == kYTLCommentIconTag)
            continue;
        ytlNoteHeartAnchor([subview convertRect:subview.bounds toView:root], best, bestArea);
        ytlWalkHeartViews(subview, root, best, bestArea);
    }
}

static void ytlWalkHeartLayers(CALayer *layer, CALayer *root, CALayer *skip, CGRect *best, CGFloat *bestArea, int depth) {
    if (!layer || depth > 8)
        return;
    if (layer != root && layer != skip)
        ytlNoteHeartAnchor([layer convertRect:layer.bounds toLayer:root], best, bestArea);
    for (CALayer *sublayer in layer.sublayers)
        ytlWalkHeartLayers(sublayer, root, skip, best, bestArea, depth + 1);
}

static CGRect ytlHeartAnchor(ASDisplayNode *node, UIView *root, CALayer *skip) {
    CGRect best = CGRectNull;
    CGFloat bestArea = 0;
    for (ASDisplayNode *child in node.subnodes)
        ytlNoteHeartAnchor(child.frame, &best, &bestArea);
    ytlWalkHeartViews(root, root, &best, &bestArea);
    ytlWalkHeartLayers(root.layer, root.layer, skip, &best, &bestArea, 0);
    if (CGRectIsNull(best))
        return root.bounds;
    return best;
}

static void ytlInstallHeart(ASDisplayNode *node, UIView *view) {
    UIImageView *icon = [view viewWithTag:kYTLCommentIconTag];
    UIColor *red = [UIColor colorWithRed:1 green:0 blue:0 alpha:1];
    CGRect anchor;
    CGFloat side = kYTLHeartSide;
    CGFloat x;
    CGFloat y;
    if (![icon isKindOfClass:[UIImageView class]]) {
        UIImage *image = [%c(QTMIcon) imageWithName:@"ic_favorite" color:red];
        if (!image)
            image = [%c(QTMIcon) imageWithName:@"ic_favorite_outlined" color:red];
        if (!image)
            return;
        icon = [[UIImageView alloc] initWithImage:image];
        icon.tag = kYTLCommentIconTag;
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.userInteractionEnabled = NO;
        [view addSubview:icon];
    }
    [view bringSubviewToFront:icon];
    anchor = ytlHeartAnchor(node, view, icon.layer);
    x = CGRectGetMaxX(anchor) - side * 0.45;
    y = CGRectGetMaxY(anchor) - side * 0.45;
    if (x < 0)
        x = 0;
    if (y < 0)
        y = 0;
    if (x + side > view.bounds.size.width)
        x = view.bounds.size.width - side;
    if (y + side > view.bounds.size.height)
        y = view.bounds.size.height - side;
    icon.frame = CGRectMake(x, y, side, side);
}

static BOOL ytlIsCountText(NSString *text) {
    if (text.length < 1 || text.length > 8)
        return NO;
    NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"0123456789KMBkmb., "];
    return [text rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound;
}

static NSString *ytlCountString(ASDisplayNode *node) {
    if ([node isKindOfClass:%c(ASTextNode)]) {
        NSString *text = [(ASTextNode *)node attributedText].string;
        if (ytlIsCountText(text))
            return text;
    }
    if (ytlIsCountText(node.accessibilityLabel))
        return node.accessibilityLabel;
    return nil;
}

static BOOL ytlIsLikeCountNode(ASDisplayNode *node) {
    if (!node || ytlCommentActionKindForNode(node))
        return NO;
    NSString *key = ytlNodeKey(node);
    if ([key isEqualToString:@"like-count"])
        return YES;
    return ytlCountString(node) != nil;
}

static void ytlPinCommentAction(ASDisplayNode *node) {
    ASDimension side = {1, kYTLCommentActionSide};
    ASLayoutElementStyleYoga *style = node.style;
    if (style.width.unit == side.unit && fabs(style.width.value - side.value) < 0.5 && style.height.unit == side.unit && fabs(style.height.value - side.value) < 0.5)
        return;
    style.width = side;
    style.height = side;
    style.minWidth = side;
    style.maxWidth = side;
    style.minHeight = side;
    style.maxHeight = side;
    [node setNeedsLayout];
}

static void ytlInstallCommentAction(UIView *view, int kind) {
    UIImageView *icon = [view viewWithTag:kYTLCommentIconTag];
    if (!icon) {
        UIImage *image = ytlCommentActionImage(kind, ytlIconColor(view));
        if (!image)
            return;
        icon = [[UIImageView alloc] initWithImage:image];
        icon.tag = kYTLCommentIconTag;
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.userInteractionEnabled = NO;
        [view addSubview:icon];
    }
    icon.frame = CGRectMake((view.bounds.size.width - kYTLCommentIconSide) / 2, (view.bounds.size.height - kYTLCommentIconSide) / 2, kYTLCommentIconSide, kYTLCommentIconSide);
    icon.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin | UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
}

static void ytlInstallRepliesChevron(ASDisplayNode *node) {
    UIView *view = node.isNodeLoaded ? node.view : nil;
    CGFloat side = 14;
    UIImageView *icon = nil;
    if (!view || view.bounds.size.height < 8 || view.bounds.size.width < 8)
        return;
    icon = [view viewWithTag:kYTLChevronTag];
    if (!icon) {
        UIImage *image = [ytlIcon(YT_CHEVRON_RIGHT) iconImageWithColor:ytlIconColor(view)];
        if (!image)
            return;
        icon = [[UIImageView alloc] initWithImage:image];
        icon.tag = kYTLChevronTag;
        icon.contentMode = UIViewContentModeScaleAspectFit;
        icon.userInteractionEnabled = NO;
        [view addSubview:icon];
    }
    icon.frame = CGRectMake(view.bounds.size.width - side, (view.bounds.size.height - side) / 2, side, side);
}

static void ytlFixComposerLabels(UIView *view, UIColor *color) {
    if (!color)
        return;
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        if (ytlColorIsNearBlack(label.textColor))
            label.textColor = color;
        NSAttributedString *fixed = ytlRecolorIfBlack(label.attributedText, color);
        if (fixed != label.attributedText)
            label.attributedText = fixed;
    } else if ([view isKindOfClass:[UITextField class]]) {
        UITextField *field = (UITextField *)view;
        if (ytlColorIsNearBlack(field.textColor))
            field.textColor = color;
        NSAttributedString *fixed = ytlRecolorIfBlack(field.attributedPlaceholder, color);
        if (fixed != field.attributedPlaceholder)
            field.attributedPlaceholder = fixed;
    }
    for (UIView *subview in view.subviews)
        ytlFixComposerLabels(subview, color);
}

static void ytlThemeEditableText(ASEditableTextNode *node) {
    UIView *view = node.isNodeLoaded ? node.view : nil;
    UIColor *placeholder = ytlResolvedTextColor(view, YES);
    UIColor *typed = ytlResolvedTextColor(view, NO);
    NSAttributedString *fixed = ytlRecolorIfBlack(node.attributedPlaceholderText, placeholder);
    if (fixed != node.attributedPlaceholderText)
        node.attributedPlaceholderText = fixed;
    UITextView *textView = node.textView;
    if (textView && typed && ytlColorIsNearBlack(textView.textColor))
        textView.textColor = typed;
    if (view)
        ytlFixComposerLabels(view, placeholder);
}

static void ytlAppendNodeText(ASDisplayNode *node, NSMutableString *text, int depth) {
    if (!node || depth > 6 || text.length > 280)
        return;
    if ([node isKindOfClass:%c(ASTextNode)]) {
        NSString *string = [(ASTextNode *)node attributedText].string;
        if (string.length)
            [text appendString:string];
    }
    NSArray *children = node.subnodes.count ? node.subnodes : node.yogaChildren;
    for (ASDisplayNode *child in children)
        ytlAppendNodeText(child, text, depth + 1);
}

static BOOL ytlTextIsGuidelines(NSString *text) {
    if (text.length < 8 || text.length > 280)
        return NO;
    if ([text rangeOfString:@"Community Guidelines" options:NSCaseInsensitiveSearch].location != NSNotFound)
        return YES;
    return [text rangeOfString:@"keep comments respectful" options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static const void *kYTLGuidelinesKey = &kYTLGuidelinesKey;

static void ytlSetPoints(ASDisplayNode *node, CGFloat width, CGFloat height) {
    ASLayoutElementStyleYoga *style = node.style;
    if (!style)
        return;
    if (style.width.unit == 1 && fabs(style.width.value - width) < 0.5 && style.height.unit == 1 && fabs(style.height.value - height) < 0.5)
        return;
    ASDimension w = {1, width};
    ASDimension h = {1, height};
    style.width = w;
    style.height = h;
    style.minWidth = w;
    style.minHeight = h;
    style.maxWidth = w;
    style.maxHeight = h;
}

static void ytlPrepareLikeNode(ASDisplayNode *node) {
    NSArray *kids = node.yogaChildren.count ? node.yogaChildren : node.subnodes;
    ASDisplayNode *count = nil;
    for (ASDisplayNode *kid in kids) {
        if (ytlIsLikeCountNode(kid)) {
            count = kid;
            break;
        }
    }
    ytlSetPoints(node, kYTLCommentActionSide, kYTLCommentActionSide);
    for (ASDisplayNode *kid in kids) {
        if (kid == count) {
            if (count.style.spacingBefore < 1)
                count.style.spacingBefore = 4;
        } else
            ytlSetPoints(kid, kYTLCommentIconSide, kYTLCommentIconSide);
    }
}

static void ytlPrepareCountNode(ASDisplayNode *node) {
    if (!ytlIsLikeCountNode(node) || node.style.spacingBefore >= 1)
        return;
    NSArray *kids = node.supernode.yogaChildren;
    NSUInteger index = [kids indexOfObject:node];
    if (index == NSNotFound || index == 0)
        return;
    if (ytlCommentActionKindForNode(kids[index - 1]) == 1)
        node.style.spacingBefore = 4;
}

static void ytlApplyLayoutBackport(ASDisplayNode *node) {
    if (!node)
        return;
    int kind = ytlCommentActionKindForNode(node);
    if (kind == 1)
        ytlPrepareLikeNode(node);
    else if (kind)
        ytlSetPoints(node, kYTLCommentActionSide, kYTLCommentActionSide);
    ytlPrepareCountNode(node);
}

static BOOL ytlProtoIsGuidelines(ASDisplayNode *node) {
    NSNumber *cached = objc_getAssociatedObject(node, kYTLGuidelinesKey);
    if (cached)
        return cached.boolValue;
    id controller = [node controller];
    if (![controller respondsToSelector:@selector(element)])
        return NO;
    ELMElement *element = [controller element];
    if (![element respondsToSelector:@selector(protoText)])
        return NO;
    NSString *proto = nil;
    @try {
        proto = element.protoText;
    } @catch (id ex) {
    }
    if (!proto)
        return NO;
    BOOL guidelines = [proto rangeOfString:@"community_guidelines"].location != NSNotFound || [proto rangeOfString:@"guidelines_container"].location != NSNotFound || [proto rangeOfString:@"id.comment.guidelines"].location != NSNotFound || [proto rangeOfString:@"reference_point"].location != NSNotFound;
    BOOL comment = [proto rangeOfString:@"id.ui.comment_cell"].location != NSNotFound || [proto rangeOfString:@"comment-item"].location != NSNotFound;
    BOOL match = guidelines && !comment;
    objc_setAssociatedObject(node, kYTLGuidelinesKey, @(match), OBJC_ASSOCIATION_RETAIN);
    return match;
}

static BOOL ytlTreeMentionsGuidelines(ASDisplayNode *node, int depth) {
    if (!node || depth > 6)
        return NO;
    NSString *identifier = node.accessibilityIdentifier;
    if ([identifier rangeOfString:@"guideline" options:NSCaseInsensitiveSearch].location != NSNotFound)
        return YES;
    NSString *key = ytlNodeKey(node);
    if ([key rangeOfString:@"guideline" options:NSCaseInsensitiveSearch].location != NSNotFound)
        return YES;
    NSArray *children = node.subnodes.count ? node.subnodes : node.yogaChildren;
    for (ASDisplayNode *child in children) {
        if (ytlTreeMentionsGuidelines(child, depth + 1))
            return YES;
    }
    return NO;
}

static BOOL ytlIsOversizedGuidelines(ASDisplayNode *node) {
    if (ytlTreeMentionsGuidelines(node, 0))
        return YES;
    if (ytlIsComponentRoot(node, @"community_guidelines.eml"))
        return YES;
    NSMutableString *text = [NSMutableString string];
    ytlAppendNodeText(node, text, 0);
    if (ytlTextIsGuidelines(text))
        return YES;
    return text.length == 0 && ytlProtoIsGuidelines(node);
}

static BOOL ytlTreeHasImage(ASDisplayNode *node, int depth) {
    if (!node || depth > 5)
        return NO;
    if ([node isKindOfClass:%c(ELMImageNode)])
        return YES;
    NSArray *children = node.subnodes.count ? node.subnodes : node.yogaChildren;
    for (ASDisplayNode *child in children) {
        if (ytlTreeHasImage(child, depth + 1))
            return YES;
    }
    return NO;
}

static BOOL ytlIsEmptyBand(ASDisplayNode *node) {
    if (![node isKindOfClass:%c(ELMCellNode)])
        return NO;
    if (node.subnodes.count > 2)
        return NO;
    NSMutableString *text = [NSMutableString string];
    ytlAppendNodeText(node, text, 0);
    return text.length == 0 && !ytlTreeHasImage(node, 0);
}

static void ytlZeroHeight(ASDisplayNode *node) {
    ASDimension zero = {1, 0};
    ASLayoutElementStyleYoga *style = node.style;
    if (style.height.unit == 1 && style.height.value == 0 && style.minHeight.unit == 1 && style.minHeight.value == 0)
        return;
    style.height = zero;
    style.minHeight = zero;
    style.maxHeight = zero;
}

static CGSize ytlGuidelinesSize(ASDisplayNode *node, CGSize size) {
    BOOL empty = size.height >= 50 && size.height <= 160 && ytlIsEmptyBand(node);
    if (size.height <= 40 || (!empty && !ytlIsOversizedGuidelines(node)))
        return size;
    NSMutableString *text = [NSMutableString string];
    ytlAppendNodeText(node, text, 0);
    if (!empty && ytlTextIsGuidelines(text))
        size.height = MIN(size.height, 48);
    else
        size.height = 0;
    if (size.height == 0)
        ytlZeroHeight(node);
    return size;
}

%group CommentChrome

%hook ASDisplayNode

- (void)layout {
    %orig;
    if (isYouTube18OrNewer || ![self isNodeLoaded])
        return;
    int kind = ytlCommentActionKindForNode(self);
    if (kind) {
        ytlPinCommentAction(self);
        UIView *view = self.view;
        if (view && view.bounds.size.width >= 8 && view.bounds.size.height >= 8) {
            if (kind == 4)
                ytlInstallHeart(self, view);
            else
                ytlInstallCommentAction(view, kind);
        }
    }
    if ([self isKindOfClass:%c(ASTextNode)] && ytlTextIsGuidelines([(ASTextNode *)self attributedText].string)) {
        UIColor *color = ytlResolvedTextColor(self.view, YES);
        NSAttributedString *fixed = ytlRecolorIfBlack([(ASTextNode *)self attributedText], color);
        if (fixed != [(ASTextNode *)self attributedText])
            ((ASTextNode *)self).attributedText = fixed;
    }
    if (ytlIsComponentRoot(self, @"view_replies_button.eml") || [self.accessibilityIdentifier isEqualToString:@"id.ui.comments.all_replies.button"])
        ytlInstallRepliesChevron(self);
    BOOL composerCandidate = [self isKindOfClass:%c(ASTextNode)] || [ytlTemplateURI(self) hasPrefix:@"composer_input.eml"] || [ytlTemplateURI(self) hasPrefix:@"comment_composer.eml"];
    if (composerCandidate && ytlIsComposerNode(self)) {
        if ([self isKindOfClass:%c(ASTextNode)]) {
            ASTextNode *textNode = (ASTextNode *)self;
            UIColor *color = ytlResolvedTextColor(self.view, YES);
            NSAttributedString *fixed = ytlRecolorIfBlack(textNode.attributedText, color);
            if (fixed != textNode.attributedText)
                textNode.attributedText = fixed;
        }
        if ([self isKindOfClass:%c(ASEditableTextNode)])
            ytlThemeEditableText((ASEditableTextNode *)self);
        else if (ytlIsComponentRoot(self, @"composer_input.eml") || ytlIsComponentRoot(self, @"comment_composer.eml"))
            ytlFixComposerLabels(self.view, ytlResolvedTextColor(self.view, YES));
    }
}

- (CGSize)calculateSizeThatFits:(CGSize)constrainedSize {
    CGSize size = %orig;
    if (isYouTube18OrNewer)
        return size;
    return ytlGuidelinesSize(self, size);
}

- (ASLayout *)layoutThatFits:(ASSizeRange)constrainedSize {
    ASLayout *layout = %orig;
    if (isYouTube18OrNewer)
        return layout;
    CGSize size = ytlGuidelinesSize(self, layout.size);
    if (size.width == layout.size.width && size.height == layout.size.height)
        return layout;
    return [%c(ASLayout) layoutWithLayoutElement:self size:size sublayouts:layout.sublayouts];
}

%end

%hook ELMEditableTextNode

- (void)applyNodeProperties {
    %orig;
    if (!isYouTube18OrNewer && ytlIsComposerNode(self))
        ytlThemeEditableText(self);
}

%end

%hook ELMNodeController

- (void)locked_applyPropertiesWithPreviousElement:(id)element {
    %orig;
    if (!isYouTube18OrNewer) {
        ytlApplyLayoutBackport(self.node);
    }
}

- (void)nodeWillCalculateLayout:(ASSizeRange)constrainedSize {
    if (!isYouTube18OrNewer) {
        ytlApplyLayoutBackport(self.node);
    }
    %orig;
}

%end

%end

%ctor {
    if (!shouldEnableTweak)
        return;
    %init(CommentChrome);
    if (%c(ELMPBBottomSheetListOptionModel) || !%c(ELMCommandResolverProxy))
        return;
    NSString *moduleFrameworkPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks/Module_Framework.framework/Module_Framework"];
    MSImageRef image = MSGetImageByName(moduleFrameworkPath.UTF8String);
    InjectYTInMemoryEntityStore = image ? (YTInMemoryEntityStoreV2 *(*)(void))MSFindSymbol(image, "_InjectYTInMemoryEntityStore") : NULL;
    if (!InjectYTInMemoryEntityStore)
        return;
    %init(CommentOverflow);
}
