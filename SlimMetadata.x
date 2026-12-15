#import "TweakHeader.h"
#import <HBLog.h>
#import <YouTubeHeader/GPBUnknownFieldSet.h>
#import <YouTubeHeader/YTIAddToPlaylistEndpoint.h>
#import <YouTubeHeader/YTIButtonRenderer.h>
#import <YouTubeHeader/YTIShareVideoEndpoint.h>
#import <YouTubeHeader/YTICommand.h>
#import <YouTubeHeader/YTIElementRenderer.h>
#import <YouTubeHeader/YTILikeEndpoint.h>
#import <YouTubeHeader/YTIRenderer.h>
#import <YouTubeHeader/YTISlimMetadataButtonRenderer.h>
#import <YouTubeHeader/YTISlimMetadataButtonSupportedRenderers.h>
#import <YouTubeHeader/YTISlimMetadataToggleButtonRenderer.h>
#import <YouTubeHeader/YTISlimVideoInformationRenderer.h>
#import <YouTubeHeader/YTISlimVideoMetadataSectionRenderer.h>
#import <YouTubeHeader/YTISlimVideoScrollableActionBarRenderer.h>
#import <YouTubeHeader/YTIToggleButtonRenderer.h>
#import <YouTubeHeader/YTLikeStatus.h>

// Models inside the section's element payloads. v17 has no generated class for
// them, so they stay unknown fields. video metadata is 377581260, the action
// bar is 413471385.
static const int32_t YTLVideoMetadataModelField = 377581260;
static const int32_t YTLYouTubeModelField = 413471385;
static const int32_t YTLInnertubeCommandField = 169495254;
static const int32_t YTLButtonViewModelField = 461054335;
static const int32_t YTLSegmentedLikeField = 484586709;
static const int32_t YTLLikeViewModelField = 484585818;
static const int32_t YTLDislikeViewModelField = 484590786;
static const int32_t YTLDownloadViewModelField = 33561776;
static const int32_t YTLAddToViewModelField = 484598023;
static const int32_t YTLToggleContainerField = 479644279;
static const int32_t YTLLikeEndpointField = 63158558;

static const int32_t YTLTitlePath[] = {6, 1019, 1, 1};
static const int32_t YTLChannelPath[] = {6, 1019, 17, 1017, 1, 1};
static const int32_t YTLViewsPath[] = {6, 1019, 17, 1017, 3, 1};
static const int32_t YTLDatePath[] = {6, 1019, 17, 1017, 4, 1};
static const int32_t YTLButtonStatePath[] = {1, YTLToggleContainerField, 1, YTLButtonViewModelField};

static GPBUnknownFieldSet *ytlFields(NSData *data) {
    GPBUnknownFieldSet *set = [[%c(GPBUnknownFieldSet) alloc] init];
    if (data.length == 0 || ![set respondsToSelector:@selector(mergeFromData:)])
        return set;
    @try {
        [set mergeFromData:data];
    } @catch (NSException *exception) {
    }
    return set;
}

static NSData *ytlBytes(GPBUnknownFieldSet *set, int32_t fieldNumber) {
    return [[set getField:fieldNumber].lengthDelimitedList firstObject];
}

static BOOL ytlIsText(NSData *data) {
    if (data.length == 0 || data.length > 400)
        return NO;
    NSString *text = [[NSString alloc] initWithBytes:data.bytes length:data.length encoding:NSUTF8StringEncoding];
    if (text.length == 0)
        return NO;
    return [text rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location == NSNotFound;
}

static NSArray<NSData *> *ytlRepeated(NSData *data, int32_t fieldNumber) {
    return [ytlFields(data) getField:fieldNumber].lengthDelimitedList ?: @[];
}

static NSData *ytlPath(NSData *data, const int32_t *path, size_t count) {
    NSData *current = data;
    for (size_t i = 0; i < count; i++) {
        current = ytlBytes(ytlFields(current), path[i]);
        if (!current)
            return nil;
    }
    return current;
}

static NSString *ytlString(NSData *data) {
    if (!ytlIsText(data))
        return nil;
    return [[NSString alloc] initWithBytes:data.bytes length:data.length encoding:NSUTF8StringEncoding];
}

static NSString *ytlStringAtPath(NSData *data, const int32_t *path, size_t count) {
    return ytlString(ytlPath(data, path, count));
}

static NSData *ytlFindField(NSData *data, int32_t fieldNumber, int depth) {
    if (depth > 14 || data.length == 0 || ytlIsText(data))
        return nil;
    GPBUnknownFieldSet *set = ytlFields(data);
    NSData *direct = ytlBytes(set, fieldNumber);
    if (direct)
        return direct;
    for (GPBUnknownField *field in set.sortedFields) {
        for (NSData *chunk in field.lengthDelimitedList) {
            NSData *nested = ytlFindField(chunk, fieldNumber, depth + 1);
            if (nested)
                return nested;
        }
    }
    return nil;
}

static YTISlimMetadataButtonSupportedRenderers *ytlSlotWithToggle(YTISlimMetadataToggleButtonRenderer *toggle) {
    YTISlimMetadataButtonSupportedRenderers *slot = [[%c(YTISlimMetadataButtonSupportedRenderers) alloc] init];
    slot.slimMetadataToggleButtonRenderer = toggle;
    return slot;
}

static YTISlimMetadataButtonSupportedRenderers *ytlSlotWithButton(YTISlimMetadataButtonRenderer *button) {
    YTISlimMetadataButtonSupportedRenderers *slot = [[%c(YTISlimMetadataButtonSupportedRenderers) alloc] init];
    slot.slimMetadataButtonRenderer = button;
    return slot;
}

static YTICommand *ytlCommandWithEndpoint(NSData *endpointData) {
    if (endpointData.length == 0)
        return nil;
    YTILikeEndpoint *endpoint = [%c(YTILikeEndpoint) parseFromData:endpointData error:nil];
    if (endpoint.serializedSize == 0)
        return nil;
    YTICommand *command = [[%c(YTICommand) alloc] init];
    command.likeEndpoint = endpoint;
    return command;
}

static YTICommand *ytlSyntheticLikeCommand(NSString *videoId, YTLikeStatus status) {
    if (videoId.length == 0)
        return nil;
    YTILikeTarget *target = [[%c(YTILikeTarget) alloc] init];
    target.videoId = videoId;
    YTILikeEndpoint *endpoint = [[%c(YTILikeEndpoint) alloc] init];
    endpoint.status = status;
    endpoint.target = target;
    YTICommand *command = [[%c(YTICommand) alloc] init];
    command.likeEndpoint = endpoint;
    return command;
}

static YTICommand *ytlCommandFromButton(NSData *buttonViewModel) {
    NSData *onTap = ytlBytes(ytlFields(buttonViewModel), 4);
    NSData *endpointData = ytlBytes(ytlFields(ytlFindField(onTap, YTLInnertubeCommandField, 0)), YTLLikeEndpointField);
    return ytlCommandWithEndpoint(endpointData);
}

static YTICommand *ytlLikeCommand(NSData *likeViewModel, BOOL toggled) {
    int32_t path[] = {1, YTLToggleContainerField, toggled ? 2 : 1, YTLButtonViewModelField, 4};
    return ytlCommandFromButton(ytlPath(likeViewModel, path, 5));
}

static void ytlCollectIdentified(NSData *data, NSString *identifier, NSMutableArray<NSData *> *found, int depth) {
    if (depth > 12 || data.length == 0 || ytlIsText(data) || found.count >= 2)
        return;
    GPBUnknownFieldSet *set = ytlFields(data);
    if ([ytlString(ytlBytes(set, 17)) isEqualToString:identifier]) {
        [found addObject:data];
        return;
    }
    for (GPBUnknownField *field in set.sortedFields) {
        for (NSData *chunk in field.lengthDelimitedList) {
            ytlCollectIdentified(chunk, identifier, found, depth + 1);
            if (found.count >= 2)
                return;
        }
    }
}

static NSString *ytlMainString(NSString *key) {
    NSString *value = [[NSBundle mainBundle] localizedStringForKey:key value:@"" table:nil];
    if (value.length == 0 || [value isEqualToString:key])
        return nil;
    return value;
}

static NSString *ytlInnerTubeString(NSString *key) {
    static NSBundle *tableBundle;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *frameworkPath = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Frameworks/Module_Framework.framework"];
        NSString *resourcePath = [[NSBundle bundleWithPath:frameworkPath] pathForResource:@"Innertube_Resources" ofType:@"bundle"];
        tableBundle = [NSBundle bundleWithPath:resourcePath];
    });
    if (!tableBundle)
        return nil;
    NSString *value = [tableBundle localizedStringForKey:key value:@"" table:@"InnerTubeDownloads"];
    if (value.length == 0 || [value isEqualToString:key])
        return nil;
    return value;
}

static YTISlimMetadataButtonSupportedRenderers *ytlLikeSlotWithCommands(BOOL dislike, NSString *videoId, YTICommand *untoggled, YTICommand *toggled) {
    NSString *resolvedVideoId = videoId.length ? videoId : untoggled.likeEndpoint.target.videoId;
    if (!untoggled)
        untoggled = ytlSyntheticLikeCommand(resolvedVideoId, dislike ? YTLikeStatusDislike : YTLikeStatusLike);
    if (!toggled)
        toggled = ytlSyntheticLikeCommand(resolvedVideoId, YTLikeStatusNeutral);
    if (!untoggled || resolvedVideoId.length == 0)
        return nil;
    NSString *title = dislike ? (ytlMainString(@"offline.dislike") ?: @"Dislike") : (ytlInnerTubeString(@"swipe.like.video.add") ?: @"Like");

    YTIToggleButtonRenderer *button = [[%c(YTIToggleButtonRenderer) alloc] init];
    button.defaultIcon = ytlIcon(dislike ? YT_DISLIKE : YT_LIKE);
    button.toggledIcon = ytlIcon(dislike ? YT_DISLIK_SELECTED : YT_LIKE_SELECTED);
    button.defaultText = ytlFormatted(title);
    button.toggledText = ytlFormatted(title);
    button.defaultServiceEndpoint = untoggled;
    button.toggledServiceEndpoint = toggled;

    YTILikeTarget *target = [[%c(YTILikeTarget) alloc] init];
    target.videoId = resolvedVideoId;

    YTIButtonSupportedRenderers *supported = [[%c(YTIButtonSupportedRenderers) alloc] init];
    supported.toggleButtonRenderer = button;

    YTISlimMetadataToggleButtonRenderer *toggle = [[%c(YTISlimMetadataToggleButtonRenderer) alloc] init];
    toggle.isLike = !dislike;
    toggle.isDislike = dislike;
    toggle.target = target;
    toggle.likeStatus = YTLikeStatusNeutral;
    toggle.button = supported;
    return ytlSlotWithToggle(toggle);
}

static YTISlimMetadataButtonSupportedRenderers *ytlLikeSlot(NSData *likeViewModel, BOOL dislike, NSString *videoId) {
    return ytlLikeSlotWithCommands(dislike, videoId, ytlLikeCommand(likeViewModel, NO), ytlLikeCommand(likeViewModel, YES));
}

static YTISlimMetadataButtonSupportedRenderers *ytlLikeSlotFromStates(NSArray<NSData *> *states, BOOL dislike, NSString *videoId) {
    NSData *untoggledState = states.firstObject;
    NSData *toggledState = states.count > 1 ? states[1] : nil;
    return ytlLikeSlotWithCommands(dislike, videoId, ytlCommandFromButton(untoggledState), ytlCommandFromButton(toggledState));
}

static NSString *ytlButtonTitle(NSData *buttonViewModel, NSString *fallbackTitle) {
    NSString *title = ytlString(ytlBytes(ytlFields(buttonViewModel), 3));
    if (title.length == 0)
        title = ytlString(ytlBytes(ytlFields(buttonViewModel), 5));
    if (title.length == 0)
        title = fallbackTitle;
    return title;
}

static YTICommand *ytlShareCommand(NSString *videoId, NSString *title) {
    Class endpointClass = %c(YTIShareVideoEndpoint);
    if (videoId.length == 0 || ![endpointClass respondsToSelector:@selector(shareVideoEndpoint)])
        return nil;
    YTIShareVideoEndpoint *endpoint = [[endpointClass alloc] init];
    endpoint.videoId = videoId;
    endpoint.videoTitle = title;
    endpoint.videoShareURL = [NSString stringWithFormat:@"https://www.youtube.com/watch?v=%@", videoId];
    YTICommand *command = [[%c(YTICommand) alloc] init];
    [command setExtension:[endpointClass shareVideoEndpoint] value:endpoint];
    return command.serializedSize > 0 ? command : nil;
}

static YTICommand *ytlSaveCommand(NSString *videoId) {
    Class endpointClass = %c(YTIAddToPlaylistEndpoint);
    if (videoId.length == 0 || ![endpointClass respondsToSelector:@selector(addToPlaylistEndpoint)])
        return nil;
    YTIAddToPlaylistEndpoint *endpoint = [[endpointClass alloc] init];
    endpoint.videoId = videoId;
    YTICommand *command = [[%c(YTICommand) alloc] init];
    [command setExtension:[endpointClass addToPlaylistEndpoint] value:endpoint];
    return command.serializedSize > 0 ? command : nil;
}

static YTISlimMetadataButtonSupportedRenderers *ytlCommandSlot(YTICommand *command, NSString *title, YTIcon iconType) {
    if (command.serializedSize == 0 || title.length == 0)
        return nil;

    YTIButtonRenderer *button = [[%c(YTIButtonRenderer) alloc] init];
    button.icon = ytlIcon(iconType);
    button.text = ytlFormatted(title);
    button.navigationEndpoint = command;
    button.size = SIZE_DEFAULT;
    button.style = STYLE_DEFAULT;

    YTIButtonSupportedRenderers *supported = [[%c(YTIButtonSupportedRenderers) alloc] init];
    supported.buttonRenderer = button;

    YTISlimMetadataButtonRenderer *renderer = [[%c(YTISlimMetadataButtonRenderer) alloc] init];
    renderer.button = supported;
    return ytlSlotWithButton(renderer);
}

static YTISlimMetadataButtonSupportedRenderers *ytlOfflineSlot(NSData *downloadViewModel) {
    NSString *title = ytlString(ytlBytes(ytlFields(downloadViewModel), 6));
    if (title.length == 0)
        title = ytlMainString(@"offline.add") ?: @"Download";

    YTIButtonRenderer *button = [[%c(YTIButtonRenderer) alloc] init];
    button.text = ytlFormatted(title);
    button.size = SIZE_DEFAULT;
    button.style = STYLE_DEFAULT;

    YTIButtonSupportedRenderers *supported = [[%c(YTIButtonSupportedRenderers) alloc] init];
    supported.buttonRenderer = button;

    YTISlimMetadataButtonRenderer *renderer = [[%c(YTISlimMetadataButtonRenderer) alloc] init];
    renderer.isOfflineButtonPlaceholder = YES;
    renderer.button = supported;
    return ytlSlotWithButton(renderer);
}

static YTISlimVideoScrollableActionBarRenderer *ytlActionBar(NSData *youtubeModel, NSString *videoId) {
    NSData *bar = ytlPath(youtubeModel, (int32_t[]){1, 2185}, 2);
    NSArray<NSData *> *buttons = ytlRepeated(bar, 1);
    if (buttons.count == 0)
        return nil;

    YTISlimVideoScrollableActionBarRenderer *renderer = [[%c(YTISlimVideoScrollableActionBarRenderer) alloc] init];
    BOOL addedLike = NO;
    BOOL addedDislike = NO;
    for (NSData *button in buttons) {
        NSData *body = ytlBytes(ytlFields(button), 10);
        NSMutableArray<NSData *> *likeStates = [NSMutableArray array];
        NSMutableArray<NSData *> *dislikeStates = [NSMutableArray array];
        if (!addedLike)
            ytlCollectIdentified(button, @"id.video.like.button", likeStates, 0);
        if (!addedDislike)
            ytlCollectIdentified(button, @"id.video.dislike.button", dislikeStates, 0);
        if (likeStates.count || dislikeStates.count) {
            if (!addedLike && likeStates.count) {
                YTISlimMetadataButtonSupportedRenderers *likeSlot = ytlLikeSlotFromStates(likeStates, NO, videoId);
                if (likeSlot) {
                    [renderer.buttonsArray addObject:likeSlot];
                    addedLike = YES;
                }
            }
            if (!addedDislike && dislikeStates.count) {
                YTISlimMetadataButtonSupportedRenderers *dislikeSlot = ytlLikeSlotFromStates(dislikeStates, YES, videoId);
                if (dislikeSlot) {
                    [renderer.buttonsArray addObject:dislikeSlot];
                    addedDislike = YES;
                }
            }
            continue;
        }
        YTISlimMetadataButtonSupportedRenderers *slot = nil;
        NSData *segmented = ytlBytes(ytlFields(body), YTLSegmentedLikeField);
        if (segmented) {
            NSData *like = ytlBytes(ytlFields(ytlBytes(ytlFields(segmented), 1)), YTLLikeViewModelField);
            NSData *dislike = ytlBytes(ytlFields(ytlBytes(ytlFields(segmented), 2)), YTLDislikeViewModelField);
            if (!addedLike) {
                YTISlimMetadataButtonSupportedRenderers *likeSlot = ytlLikeSlot(like, NO, videoId);
                if (likeSlot) {
                    [renderer.buttonsArray addObject:likeSlot];
                    addedLike = YES;
                }
            }
            if (!addedDislike) {
                YTISlimMetadataButtonSupportedRenderers *dislikeSlot = ytlLikeSlot(dislike, YES, videoId);
                if (dislikeSlot) {
                    [renderer.buttonsArray addObject:dislikeSlot];
                    addedDislike = YES;
                }
            }
            continue;
        }
        NSData *download = ytlBytes(ytlFields(body), YTLDownloadViewModelField);
        if (download) {
            slot = ytlOfflineSlot(download);
        } else {
            NSData *plain = ytlBytes(ytlFields(body), YTLButtonViewModelField);
            NSString *identifier = ytlString(ytlBytes(ytlFields(plain), 17));
            NSString *saveTitle = ytlMainString(@"offline.watch.save_to_playlist_button") ?: @"Save";
            if ([identifier isEqualToString:@"id.video.share.button"]) {
                NSString *shareTitle = ytlButtonTitle(plain, ytlMainString(@"offline.watch.share_button") ?: @"Share");
                slot = ytlCommandSlot(ytlShareCommand(videoId, shareTitle), shareTitle, YT_SHARE);
            } else if ([identifier isEqualToString:@"id.video.add_to.button"]) {
                slot = ytlCommandSlot(ytlSaveCommand(videoId), ytlButtonTitle(plain, saveTitle), YT_BOOKMARK_BORDER);
            } else {
                NSData *addTo = ytlBytes(ytlFields(body), YTLAddToViewModelField);
                NSData *addButton = ytlPath(addTo, YTLButtonStatePath, 4);
                if (addButton)
                    slot = ytlCommandSlot(ytlSaveCommand(videoId), ytlButtonTitle(addButton, saveTitle), YT_BOOKMARK_BORDER);
            }
        }
        if (slot)
            [renderer.buttonsArray addObject:slot];
    }
    return renderer.buttonsArray.count ? renderer : nil;
}

static NSString *ytlSubtitle(NSData *metadata) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSString *channel = ytlStringAtPath(metadata, YTLChannelPath, 6);
    NSString *views = ytlStringAtPath(metadata, YTLViewsPath, 6);
    NSString *date = ytlStringAtPath(metadata, YTLDatePath, 6);
    if (channel.length)
        [parts addObject:channel];
    if (views.length)
        [parts addObject:views];
    if (date.length)
        [parts addObject:date];
    return parts.count ? [parts componentsJoinedByString:@" · "] : nil;
}

static GPBExtensionDescriptor *ytlSlimExtension(SEL selector) {
    Class root = %c(YTISlimVideoMetadataSectionRendererRoot);
    if (![root respondsToSelector:selector])
        return nil;
    if (selector == @selector(slimVideoInformationRenderer))
        return [root slimVideoInformationRenderer];
    if (selector == @selector(slimVideoScrollableActionBarRenderer))
        return [root slimVideoScrollableActionBarRenderer];
    return nil;
}

// The watch feed flattens each contents item with firstSubmessage. That is the
// object that creates YTSlimVideoDetailsActionView, so the slim renderer has to
// be an extension on a YTIRenderer in contentsArray.
static YTIRenderer *ytlBox(GPBExtensionDescriptor *extension, GPBMessage *value) {
    if (!extension || !value)
        return nil;
    YTIRenderer *box = [[%c(YTIRenderer) alloc] init];
    @try {
        [box setExtension:extension value:value];
    } @catch (NSException *exception) {
        return nil;
    }
    return box;
}

static BOOL ytlSlotIsOffline(YTISlimMetadataButtonSupportedRenderers *slot) {
    return [slot respondsToSelector:@selector(slimButton_isOfflineButton)] && [slot slimButton_isOfflineButton];
}

static BOOL ytlSlotIsSave(YTISlimMetadataButtonSupportedRenderers *slot) {
    if ([slot respondsToSelector:@selector(slimButton_isAddToButton)] && [slot slimButton_isAddToButton])
        return YES;
    return slot.slimMetadataButtonRenderer.button.buttonRenderer.icon.iconType == YT_BOOKMARK_BORDER;
}

static void ytlEnsureExtraButtons(YTISlimVideoScrollableActionBarRenderer *bar, NSString *videoId) {
    if (!bar)
        return;
    BOOL hasOffline = NO;
    BOOL hasSave = NO;
    for (YTISlimMetadataButtonSupportedRenderers *slot in bar.buttonsArray) {
        if (ytlSlotIsOffline(slot))
            hasOffline = YES;
        if (ytlSlotIsSave(slot))
            hasSave = YES;
    }
    if (!hasOffline) {
        YTISlimMetadataButtonSupportedRenderers *slot = ytlOfflineSlot(nil);
        if (slot)
            [bar.buttonsArray addObject:slot];
    }
    if (!hasSave) {
        NSString *title = ytlMainString(@"offline.watch.save_to_playlist_button") ?: @"Save";
        YTISlimMetadataButtonSupportedRenderers *slot = ytlCommandSlot(ytlSaveCommand(videoId), title, YT_BOOKMARK_BORDER);
        if (slot)
            [bar.buttonsArray addObject:slot];
    }
}

static void ytlAppendMissingButtons(YTISlimVideoScrollableActionBarRenderer *existing, YTISlimVideoScrollableActionBarRenderer *translated) {
    if (!existing || !translated)
        return;
    BOOL hasOffline = NO;
    BOOL hasSave = NO;
    for (YTISlimMetadataButtonSupportedRenderers *slot in existing.buttonsArray) {
        if (ytlSlotIsOffline(slot))
            hasOffline = YES;
        if (ytlSlotIsSave(slot))
            hasSave = YES;
    }
    for (YTISlimMetadataButtonSupportedRenderers *slot in translated.buttonsArray) {
        if (!hasOffline && ytlSlotIsOffline(slot)) {
            [existing.buttonsArray addObject:slot];
            hasOffline = YES;
        } else if (!hasSave && ytlSlotIsSave(slot)) {
            [existing.buttonsArray addObject:slot];
            hasSave = YES;
        }
    }
}

static BOOL ytlHasRealExtension(YTIRenderer *item, GPBExtensionDescriptor *extension) {
    if (!extension || ![item hasExtension:extension])
        return NO;
    id renderer = [item getExtension:extension];
    if ([renderer isKindOfClass:%c(YTISlimVideoInformationRenderer)])
        return !((YTISlimVideoInformationRenderer *)renderer).isCompactifyVideoMetadataPlaceholder;
    return YES;
}

static void ytlReplace(NSMutableArray *contents, NSInteger index, id box) {
    if (index == NSNotFound || !box)
        return;
    [contents replaceObjectAtIndex:(NSUInteger)index withObject:box];
}

static void ytlTranslateSlimSection(YTISlimVideoMetadataSectionRenderer *section) {
    if (%c(ELMThemeStore))
        return;
    Class root = %c(YTISlimVideoMetadataSectionRendererRoot);
    if (!root || !%c(YTIRenderer))
        return;

    GPBExtensionDescriptor *infoExtension = ytlSlimExtension(@selector(slimVideoInformationRenderer));
    GPBExtensionDescriptor *barExtension = ytlSlimExtension(@selector(slimVideoScrollableActionBarRenderer));
    if (!infoExtension && !barExtension)
        return;

    BOOL hasInfo = NO;
    BOOL hasBar = NO;
    YTISlimVideoScrollableActionBarRenderer *existingBar = nil;
    NSData *metadata = nil;
    NSData *action = nil;
    NSInteger metadataIndex = NSNotFound;
    NSInteger actionIndex = NSNotFound;
    for (NSUInteger index = 0; index < section.contentsArray.count; index++) {
        id item = section.contentsArray[index];
        if (![item isKindOfClass:%c(YTIRenderer)])
            continue;
        YTIRenderer *renderer = item;
        if (ytlHasRealExtension(renderer, infoExtension))
            hasInfo = YES;
        if (ytlHasRealExtension(renderer, barExtension)) {
            hasBar = YES;
            existingBar = [renderer getExtension:barExtension];
        }
        NSData *payload = renderer.elementRenderer.elementData;
        if (payload.length == 0)
            continue;
        if (!metadata) {
            metadata = ytlFindField(payload, YTLVideoMetadataModelField, 0);
            if (metadata)
                metadataIndex = (NSInteger)index;
        }
        if (!action) {
            action = ytlFindField(payload, YTLYouTubeModelField, 0);
            if (action)
                actionIndex = (NSInteger)index;
        }
    }
    YTIRenderer *infoBox = nil;
    NSString *title = nil;
    if (!hasInfo && metadata.length) {
        title = ytlStringAtPath(metadata, YTLTitlePath, 4);
        if (title.length) {
            YTISlimVideoInformationRenderer *information = [[%c(YTISlimVideoInformationRenderer) alloc] init];
            information.title = ytlFormatted(title);
            information.collapsedSubtitle = ytlFormatted(ytlSubtitle(metadata));
            infoBox = ytlBox(infoExtension, information);
        }
    }

    YTIRenderer *barBox = nil;
    YTISlimVideoScrollableActionBarRenderer *bar = action.length ? ytlActionBar(action, section.videoId) : nil;
    YTISlimVideoScrollableActionBarRenderer *shownBar = nil;
    if (hasBar && existingBar.buttonsArray.count > 0) {
        ytlAppendMissingButtons(existingBar, bar);
        shownBar = existingBar;
    } else if (bar) {
        barBox = ytlBox(barExtension, bar);
        shownBar = bar;
    }
    ytlEnsureExtraButtons(shownBar, section.videoId);
    if (!infoBox && !barBox)
        return;

    NSMutableArray *contents = section.contentsArray;
    if (metadataIndex != NSNotFound && metadataIndex == actionIndex) {
        id first = infoBox ?: barBox;
        id second = (infoBox && barBox) ? barBox : nil;
        if (first)
            [contents replaceObjectAtIndex:(NSUInteger)metadataIndex withObject:first];
        if (second)
            [contents insertObject:second atIndex:(NSUInteger)metadataIndex + 1];
    } else if (metadataIndex > actionIndex) {
        ytlReplace(contents, metadataIndex, infoBox);
        ytlReplace(contents, actionIndex, barBox);
    } else {
        ytlReplace(contents, actionIndex, barBox);
        ytlReplace(contents, metadataIndex, infoBox);
    }
    HBLogDebug(@"[YouTubeLegacy] translated slim metadata title=%@ buttons=%lu", title, (unsigned long)bar.buttonsArray.count);
}

%hook YTISlimVideoMetadataSectionRenderer

- (id)sectionRendererDataSourceWithService:(id)service params:(id)params {
    ytlTranslateSlimSection(self);
    return %orig;
}

%end

%ctor {
    if (!shouldEnableTweak)
        return;
    %init;
}
