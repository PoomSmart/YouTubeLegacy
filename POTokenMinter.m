#import "POTokenMinter.h"
#import "TweakHeader.h"
#import <HBLog.h>

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static NSString * const kYTLJNNRequestKey = @"O43z0dpjhgX20SCx4KAo";
static NSString * const kYTLJNNAPIKey = @"AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw";

static NSString *YTLJSQuoted(NSString *value) {
    if (!value)
        return @"\"\"";
    NSMutableString *escaped = [NSMutableString stringWithString:value];
    [escaped replaceOccurrencesOfString:@"\\" withString:@"\\\\" options:0 range:NSMakeRange(0, escaped.length)];
    [escaped replaceOccurrencesOfString:@"\"" withString:@"\\\"" options:0 range:NSMakeRange(0, escaped.length)];
    [escaped replaceOccurrencesOfString:@"\n" withString:@"\\n" options:0 range:NSMakeRange(0, escaped.length)];
    [escaped replaceOccurrencesOfString:@"\r" withString:@"\\r" options:0 range:NSMakeRange(0, escaped.length)];
    return [NSString stringWithFormat:@"\"%@\"", escaped];
}

static NSString *YTLPercentUnescape(NSString *value) {
    if (!value.length)
        return value;
    NSString *unescaped = [value stringByRemovingPercentEncoding];
    return unescaped.length ? unescaped : value;
}

static NSError *YTLPOTokenError(NSString *message) {
    return [NSError errorWithDomain:@"YouTubeLegacy.POToken" code:1 userInfo:@{ NSLocalizedDescriptionKey: message ?: @"" }];
}

static NSURLSession *YTLPOTokenSession(void) {
    static NSURLSession *session;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = 20;
        config.HTTPCookieStorage = [NSHTTPCookieStorage sharedCookieStorageForGroupContainerIdentifier:@"com.ps.ytlegacy.web"];
        config.HTTPShouldSetCookies = YES;
        config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyAlways;
        config.URLCache = nil;
        session = [NSURLSession sessionWithConfiguration:config];
    });
    return session;
}

static void YTLPOTokenPOST(NSURL *url, NSDictionary *headers, NSData *body, void (^callback)(NSData *data, NSError *error)) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    [headers enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        [request setValue:value forHTTPHeaderField:key];
    }];
    [[YTLPOTokenSession() dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        callback(data, error);
    }] resume];
}

static void YTLPOTokenGET(NSURL *url, NSDictionary *headers, void (^callback)(NSData *data, NSError *error)) {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"GET";
    [headers enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        [request setValue:value forHTTPHeaderField:key];
    }];
    [[YTLPOTokenSession() dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        callback(data, error);
    }] resume];
}

static NSString *YTLJSObjectToJSONString(NSString *jsObject) {
    NSMutableString *parseStep1 = [jsObject mutableCopy];
    NSRegularExpression *hexEscapeRegex = [NSRegularExpression regularExpressionWithPattern:@"\\\\x([0-9a-fA-F]{2})" options:0 error:nil];
    NSArray *matches = [hexEscapeRegex matchesInString:parseStep1 options:0 range:NSMakeRange(0, parseStep1.length)];
    for (NSTextCheckingResult *match in [matches reverseObjectEnumerator]) {
        NSString *hex = [parseStep1 substringWithRange:[match rangeAtIndex:1]];
        unsigned int value = 0;
        [[NSScanner scannerWithString:hex] scanHexInt:&value];
        NSString *replacement = [NSString stringWithFormat:@"%C", (unichar)value];
        [parseStep1 replaceCharactersInRange:[match rangeAtIndex:0] withString:replacement];
    }

    NSRegularExpression *trailingComma = [NSRegularExpression regularExpressionWithPattern:@",\\s*([}\\]])" options:0 error:nil];
    NSString *parseStep2 = [trailingComma stringByReplacingMatchesInString:parseStep1 options:0 range:NSMakeRange(0, parseStep1.length) withTemplate:@"$1"];

    NSScanner *scanner = [NSScanner scannerWithString:parseStep2];
    scanner.charactersToBeSkipped = nil;
    NSMutableString *parseStep3 = [NSMutableString string];
    NSUInteger length = parseStep2.length;
    while (![scanner isAtEnd]) {
        NSUInteger loc = scanner.scanLocation;
        unichar c = [parseStep2 characterAtIndex:loc];
        if (c == '\'') {
            NSUInteger i = loc + 1;
            NSMutableString *content = [NSMutableString string];
            while (i < length) {
                unichar ch = [parseStep2 characterAtIndex:i];
                if (ch == '\\' && i + 1 < length) {
                    unichar next = [parseStep2 characterAtIndex:i + 1];
                    if (next == '\'') {
                        [content appendString:@"'"];
                        i += 2;
                        continue;
                    }
                    [content appendFormat:@"%C%C", ch, next];
                    i += 2;
                    continue;
                }
                if (ch == '"') {
                    [content appendString:@"\\\""];
                    i += 1;
                    continue;
                }
                if (ch == '\'')
                    break;
                [content appendFormat:@"%C", ch];
                i += 1;
            }
            [parseStep3 appendString:@"\""];
            [parseStep3 appendString:content];
            [parseStep3 appendString:@"\""];
            scanner.scanLocation = (i < length) ? i + 1 : length;
        } else {
            [parseStep3 appendFormat:@"%C", c];
            scanner.scanLocation = loc + 1;
        }
    }
    return parseStep3;
}

static NSDictionary *YTLDescrambleChallenge(NSString *scrambled, NSError **error) {
    NSData *raw = [[NSData alloc] initWithBase64EncodedString:scrambled options:NSDataBase64DecodingIgnoreUnknownCharacters];
    if (!raw.length) {
        if (error)
            *error = YTLPOTokenError(@"empty scrambled challenge");
        return nil;
    }
    NSMutableData *deciphered = [NSMutableData dataWithLength:raw.length];
    const unsigned char *src = raw.bytes;
    unsigned char *dst = deciphered.mutableBytes;
    for (NSUInteger i = 0; i < raw.length; i++)
        dst[i] = (unsigned char)(src[i] + 97);
    id json = [NSJSONSerialization JSONObjectWithData:deciphered options:0 error:error];
    return [json isKindOfClass:[NSArray class]] || [json isKindOfClass:[NSDictionary class]] ? json : nil;
}

@interface YTLPOTokenMinter () <UIWebViewDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UIWebView *webView;
@property (nonatomic, copy) NSString *ytCfg;
@property (nonatomic, copy) NSString *safeScript;
@property (nonatomic, copy) NSString *program;
@property (nonatomic, copy) NSString *globalName;
@property (nonatomic, copy) NSString *integrityToken;
@property (nonatomic, copy) void (^webViewReadyCallback)(void);
@property (nonatomic, copy) void (^vmReadyCallback)(void);
@property (nonatomic, copy) void (^poReadyCallback)(void);
@property (nonatomic, copy) void (^botguardResponseCallback)(NSString *response);
@property (nonatomic, assign) BOOL starting;
@property (nonatomic, assign) BOOL webViewReady;
@property (nonatomic, assign) BOOL readyToMint;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *tokenCache;
@property (nonatomic, strong) NSObject *tokenLock;
@property (nonatomic, copy) NSString *nsigJS;
@property (nonatomic, assign) NSInteger nsigSignatureTimestamp;
@property (nonatomic, assign) BOOL nsigLoaded;
@property (nonatomic, copy) NSString *userAgent;
@end

@implementation YTLPOTokenMinter

+ (instancetype)sharedMinter {
    static YTLPOTokenMinter *minter;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        minter = [[YTLPOTokenMinter alloc] init];
    });
    return minter;
}

- (NSDictionary *)ytCfgJSON {
    if (!self.ytCfg.length)
        return nil;
    NSData *data = [self.ytCfg dataUsingEncoding:NSUTF8StringEncoding];
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [json isKindOfClass:[NSDictionary class]] ? json : nil;
}

- (NSString *)webVisitorData {
    NSDictionary *json = [self ytCfgJSON];
    NSString *visitorData = json[@"VISITOR_DATA"];
    if (![visitorData isKindOfClass:[NSString class]] || !visitorData.length)
        visitorData = json[@"INNERTUBE_CONTEXT"][@"client"][@"visitorData"];
    return [visitorData isKindOfClass:[NSString class]] ? visitorData : nil;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _tokenCache = [NSMutableDictionary dictionary];
        _tokenLock = [[NSObject alloc] init];
    }
    return self;
}

- (void)start {
    if (self.starting || self.readyToMint)
        return;
    self.starting = YES;
    HBLogDebug(@"po token minter starting");
    [self setupNSig];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationBecameActive) name:UIApplicationDidBecomeActiveNotification object:nil];
    if (UIApplication.sharedApplication && UIApplication.sharedApplication.applicationState == UIApplicationStateActive)
        [self applicationBecameActive];
}

- (void)applicationBecameActive {
    if (self.webView || self.readyToMint)
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self loadWebViewThenSetup];
    });
}

- (NSString *)solverHTMLPath {
    NSString *path = [TweakBundle() pathForResource:@"challenge_solver" ofType:@"html"];
    if (path.length)
        return path;
    return [[TweakBundle() bundlePath] stringByAppendingPathComponent:@"challenge_solver.html"];
}

- (void)loadWebViewThenSetup {
    if (self.webView)
        return;
    NSError *error = nil;
    NSString *html = [NSString stringWithContentsOfFile:[self solverHTMLPath] encoding:NSUTF8StringEncoding error:&error];
    if (!html.length) {
        HBLogDebug(@"po token missing challenge_solver.html: %@", error);
        self.starting = NO;
        return;
    }

    UIWindow *host = UIApplication.sharedApplication.keyWindow;
    if (!host) {
        for (UIWindow *window in UIApplication.sharedApplication.windows) {
            if (!window.hidden) {
                host = window;
                break;
            }
        }
    }
    if (!host) {
        self.window = [[UIWindow alloc] initWithFrame:CGRectMake(-500, -500, 100, 100)];
        self.window.rootViewController = [[UIViewController alloc] init];
        self.window.windowLevel = UIWindowLevelNormal - 1;
        self.window.hidden = NO;
        host = self.window;
    }

    self.webView = [[UIWebView alloc] initWithFrame:CGRectMake(-500, -500, 100, 100)];
    self.webView.hidden = NO;
    self.webView.delegate = self;
    UIView *container = (host == self.window) ? self.window.rootViewController.view : host;
    [container addSubview:self.webView];
    self.userAgent = [self.webView stringByEvaluatingJavaScriptFromString:@"navigator.userAgent"];
    HBLogDebug(@"po token ua=%@", self.userAgent);

    __weak YTLPOTokenMinter *weakSelf = self;
    self.webViewReadyCallback = ^{
        [weakSelf fetchChallengeThenStartVM];
    };
    [self.webView loadHTMLString:html baseURL:[NSURL URLWithString:@"https://www.youtube.com/"]];
}

- (void)eval:(NSString *)script {
    if (!script.length || !self.webView)
        return;
    if ([NSThread isMainThread])
        [self.webView stringByEvaluatingJavaScriptFromString:script];
    else
        dispatch_sync(dispatch_get_main_queue(), ^{
            [self.webView stringByEvaluatingJavaScriptFromString:script];
        });
}

- (void)fetchJSONFromJNN:(NSString *)method body:(NSDictionary *)body callback:(void (^)(NSDictionary *json, NSError *error))callback {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://www.youtube.com/api/jnn/v1/%@?noauth=1", method]];
    NSData *payload = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    NSMutableDictionary *headers = [@{
        @"content-type": @"application/json",
        @"x-goog-api-key": kYTLJNNAPIKey,
        @"x-user-agent": @"grpc-web-javascript/0.1"
    } mutableCopy];
    if (self.userAgent.length)
        headers[@"User-Agent"] = self.userAgent;
    YTLPOTokenPOST(url, headers, payload, ^(NSData *data, NSError *error) {
        if (error || !data.length) {
            callback(nil, error ?: YTLPOTokenError(@"empty jnn response"));
            return;
        }
        NSError *jsonError = nil;
        id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
        if (![json isKindOfClass:[NSDictionary class]]) {
            callback(nil, jsonError ?: YTLPOTokenError(@"jnn json not a dictionary"));
            return;
        }
        callback(json, nil);
    });
}

- (void)applyBGChallenge:(NSDictionary *)json vmURL:(NSString *)vmURL completion:(void (^)(NSError *error))completion {
    NSDictionary *bgChallenge = [json[@"bgChallenge"] isKindOfClass:[NSDictionary class]] ? json[@"bgChallenge"] : json;
    self.program = [bgChallenge[@"program"] isKindOfClass:[NSString class]] ? bgChallenge[@"program"] : nil;
    self.globalName = [bgChallenge[@"globalName"] isKindOfClass:[NSString class]] ? bgChallenge[@"globalName"] : nil;
    if (!vmURL.length) {
        id interpreterUrl = bgChallenge[@"interpreterUrl"];
        if ([interpreterUrl isKindOfClass:[NSDictionary class]])
            vmURL = interpreterUrl[@"privateDoNotAccessOrElseTrustedResourceUrlWrappedValue"];
        else if ([interpreterUrl isKindOfClass:[NSString class]])
            vmURL = interpreterUrl;
    }
    if (!self.program.length || !self.globalName.length || !vmURL.length) {
        completion(YTLPOTokenError(@"incomplete botguard challenge"));
        return;
    }
    if (![vmURL hasPrefix:@"http"])
        vmURL = [@"https:" stringByAppendingString:vmURL];
    YTLPOTokenGET([NSURL URLWithString:vmURL], nil, ^(NSData *data, NSError *error) {
        if (error || !data.length) {
            completion(error ?: YTLPOTokenError(@"botguard interpreter fetch failed"));
            return;
        }
        self.safeScript = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!self.safeScript.length) {
            completion(YTLPOTokenError(@"empty botguard interpreter"));
            return;
        }
        completion(nil);
    });
}

- (void)fetchChallengeFromHomepage:(void (^)(NSError *error))completion {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://www.youtube.com/"]];
    [request setValue:@"hideBrowserUpgradeBox=true" forHTTPHeaderField:@"Cookie"];
    [request setValue:@"Mozilla/5.0 (X11; Linux x86_64; rv:153.0) Gecko/20100101 Firefox/153.0" forHTTPHeaderField:@"User-Agent"];
    [[YTLPOTokenSession() dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (error || !data.length) {
            completion(error ?: YTLPOTokenError(@"homepage fetch failed"));
            return;
        }
        NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSError *regexError = nil;
        NSRegularExpression *ytCfgRegex = [NSRegularExpression regularExpressionWithPattern:@"ytcfg\\.set\\((\\{.+?\\})\\);" options:NSRegularExpressionDotMatchesLineSeparators error:&regexError];
        NSRegularExpression *attestationRegex = [NSRegularExpression regularExpressionWithPattern:@"window\\.ytAtN\\(\\s*(\\{[\\s\\S]*?\\})\\s*\\)" options:NSRegularExpressionDotMatchesLineSeparators error:&regexError];
        NSTextCheckingResult *ytCfgMatch = [ytCfgRegex firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
        if (ytCfgMatch && ytCfgMatch.numberOfRanges > 1)
            self.ytCfg = [html substringWithRange:[ytCfgMatch rangeAtIndex:1]];
        NSTextCheckingResult *attestationMatch = [attestationRegex firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
        if (!attestationMatch || attestationMatch.numberOfRanges < 2) {
            completion(YTLPOTokenError(@"missing ytAtN attestation"));
            return;
        }
        NSString *jsonText = YTLJSObjectToJSONString([html substringWithRange:[attestationMatch rangeAtIndex:1]]);
        NSError *jsonError = nil;
        NSDictionary *attestation = [NSJSONSerialization JSONObjectWithData:[jsonText dataUsingEncoding:NSUTF8StringEncoding] options:0 error:&jsonError];
        NSString *inner = attestation[@"R"];
        NSDictionary *challenge = inner.length ? [NSJSONSerialization JSONObjectWithData:[inner dataUsingEncoding:NSUTF8StringEncoding] options:0 error:&jsonError] : nil;
        if (![challenge isKindOfClass:[NSDictionary class]]) {
            completion(jsonError ?: YTLPOTokenError(@"attestation json failed"));
            return;
        }
        [self applyBGChallenge:challenge vmURL:nil completion:completion];
    }] resume];
}

- (void)fetchChallengeFromCreate:(void (^)(NSError *error))completion {
    [self fetchJSONFromJNN:@"Create" body:@{ @"requestKey": kYTLJNNRequestKey } callback:^(NSDictionary *json, NSError *error) {
        if (error) {
            [self fetchJSONFromJNN:@"Create" body:@{ @"request_key": kYTLJNNRequestKey } callback:^(NSDictionary *json2, NSError *error2) {
                if (error2) {
                    completion(error2);
                    return;
                }
                [self applyCreateResponse:json2 completion:completion];
            }];
            return;
        }
        [self applyCreateResponse:json completion:completion];
    }];
}

- (void)applyCreateResponse:(NSDictionary *)json completion:(void (^)(NSError *error))completion {
    NSString *scrambled = json[@"challenge"];
    if (!scrambled.length) {
        [self applyBGChallenge:json vmURL:nil completion:completion];
        return;
    }
    NSError *error = nil;
    id descrambled = YTLDescrambleChallenge(scrambled, &error);
    if ([descrambled isKindOfClass:[NSDictionary class]]) {
        [self applyBGChallenge:descrambled vmURL:nil completion:completion];
        return;
    }
    if (![descrambled isKindOfClass:[NSArray class]] || [descrambled count] < 6) {
        completion(error ?: YTLPOTokenError(@"descramble failed"));
        return;
    }
    NSArray *array = descrambled;
    if ([array[1] isKindOfClass:[NSArray class]]) {
        for (id script in array[1]) {
            if ([script isKindOfClass:[NSString class]] && [script length]) {
                self.safeScript = script;
                break;
            }
        }
    }
    NSString *resourceURL = nil;
    if ([array[2] isKindOfClass:[NSArray class]]) {
        for (id url in array[2]) {
            if ([url isKindOfClass:[NSString class]] && [url length]) {
                resourceURL = url;
                break;
            }
        }
    }
    self.program = [array[4] isKindOfClass:[NSString class]] ? array[4] : nil;
    self.globalName = [array[5] isKindOfClass:[NSString class]] ? array[5] : nil;
    if (self.safeScript.length) {
        completion(self.program.length && self.globalName.length ? nil : YTLPOTokenError(@"incomplete create challenge"));
        return;
    }
    NSDictionary *wrapped = @{
        @"program": self.program ?: @"",
        @"globalName": self.globalName ?: @"",
        @"interpreterUrl": @{ @"privateDoNotAccessOrElseTrustedResourceUrlWrappedValue": resourceURL ?: @"" }
    };
    [self applyBGChallenge:wrapped vmURL:resourceURL completion:completion];
}

- (void)fetchChallengeThenStartVM {
    [self fetchChallengeFromHomepage:^(NSError *error) {
        if (!error) {
            [self startBotguardVM];
            return;
        }
        HBLogDebug(@"po token homepage challenge failed: %@", error);
        [self fetchChallengeFromCreate:^(NSError *createError) {
            if (createError) {
                HBLogDebug(@"po token create challenge failed: %@", createError);
                self.starting = NO;
                return;
            }
            [self startBotguardVM];
        }];
    }];
}

- (void)startBotguardVM {
    dispatch_async(dispatch_get_main_queue(), ^{
        __weak YTLPOTokenMinter *weakSelf = self;
        self.vmReadyCallback = ^{
            [weakSelf requestIntegrityToken];
        };
        if (self.ytCfg.length)
            [self eval:[NSString stringWithFormat:@"window.yt = { config_: %@ };", self.ytCfg]];
        [self eval:self.safeScript];
        [self eval:[NSString stringWithFormat:@"runBotguardChallenge(%@, %@)", YTLJSQuoted(self.program), YTLJSQuoted(self.globalName)]];
        HBLogDebug(@"po token botguard vm starting");
    });
}

- (void)requestIntegrityToken {
    __weak YTLPOTokenMinter *weakSelf = self;
    self.botguardResponseCallback = ^(NSString *response) {
        if (!response.length) {
            HBLogDebug(@"po token empty botguard response");
            weakSelf.starting = NO;
            return;
        }
        [weakSelf fetchJSONFromJNN:@"GenerateIT" body:@{
            @"request_key": kYTLJNNRequestKey,
            @"botguard_response": response
        } callback:^(NSDictionary *json, NSError *error) {
            NSString *token = json[@"integrityToken"];
            if (!token.length) {
                HBLogDebug(@"po token GenerateIT failed: %@ %@", error, json);
                weakSelf.starting = NO;
                return;
            }
            weakSelf.integrityToken = token;
            dispatch_async(dispatch_get_main_queue(), ^{
                weakSelf.poReadyCallback = ^{
                    HBLogDebug(@"po token minter ready");
                };
                [weakSelf eval:[NSString stringWithFormat:@"processIntegrityToken(%@)", YTLJSQuoted(token)]];
            });
        }];
    };
    [self eval:@"createPOSignalOutput();"];
}

- (NSString *)tokenForBinding:(NSString *)binding {
    if (!binding.length || !self.readyToMint)
        return nil;
    @synchronized (self.tokenLock) {
        NSString *cached = self.tokenCache[binding];
        if (cached.length)
            return cached;
    }
    __block NSString *token = nil;
    void (^mint)(void) = ^{
        token = [self.webView stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:@"mintPOToken(%@)", YTLJSQuoted(binding)]];
    };
    if ([NSThread isMainThread])
        mint();
    else
        dispatch_sync(dispatch_get_main_queue(), mint);
    if (!token.length || [token isEqualToString:@"undefined"] || [token isEqualToString:@"null"])
        return nil;
    @synchronized (self.tokenLock) {
        self.tokenCache[binding] = token;
    }
    HBLogDebug(@"po token minted length=%lu", (unsigned long)token.length);
    return token;
}

- (NSString *)nsigCachePath {
    return [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"ytl_nsig.plist"];
}

- (void)applyNSigJS:(NSString *)js {
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"\"signatureTimestampVar\": \"(\\d+)\"" options:0 error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:js options:0 range:NSMakeRange(0, js.length)];
    NSInteger timestamp = match ? [[js substringWithRange:[match rangeAtIndex:1]] integerValue] : 0;
    if (!timestamp)
        return;
    dispatch_async(dispatch_get_main_queue(), ^{
        self.nsigJS = js;
        self.nsigSignatureTimestamp = timestamp;
        self.nsigLoaded = NO;
        HBLogDebug(@"nsig ready sts=%ld", (long)timestamp);
    });
}

- (void)setupNSig {
    NSDictionary *cache = [NSDictionary dictionaryWithContentsOfFile:[self nsigCachePath]];
    NSString *js = cache[@"js"];
    NSDate *date = cache[@"date"];
    if ([js isKindOfClass:[NSString class]])
        [self applyNSigJS:js];
    if ([date isKindOfClass:[NSDate class]] && [date timeIntervalSinceNow] > -604800)
        return;
    YTLPOTokenGET([NSURL URLWithString:@"https://preloading.dev/tweaks/tubereplacer/nsig_function.php"], nil, ^(NSData *data, NSError *error) {
        NSString *fresh = data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        if (![fresh hasPrefix:@"// tubereplacer n/sig"]) {
            HBLogDebug(@"nsig fetch failed %@", error);
            return;
        }
        [@{ @"js": fresh, @"date": [NSDate date] } writeToFile:[self nsigCachePath] atomically:YES];
        [self applyNSigJS:fresh];
    });
}

- (NSInteger)signatureTimestamp {
    return self.nsigSignatureTimestamp;
}

- (NSString *)decipherN:(NSString *)n {
    if (!n.length)
        return nil;
    __block NSString *result = nil;
    void (^solve)(void) = ^{
        if (!self.webViewReady || !self.nsigJS.length)
            return;
        if (!self.nsigLoaded) {
            [self.webView stringByEvaluatingJavaScriptFromString:self.nsigJS];
            self.nsigLoaded = YES;
        }
        result = [self.webView stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:@"process(%@, \"\", \"\")", YTLJSQuoted(n)]];
    };
    if ([NSThread isMainThread])
        solve();
    else
        dispatch_sync(dispatch_get_main_queue(), solve);
    NSData *data = [result dataUsingEncoding:NSUTF8StringEncoding];
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSString *solved = [json isKindOfClass:[NSDictionary class]] ? json[@"n"] : nil;
    return [solved isKindOfClass:[NSString class]] && solved.length ? solved : nil;
}

- (BOOL)webView:(UIWebView *)webView shouldStartLoadWithRequest:(NSURLRequest *)request navigationType:(UIWebViewNavigationType)navigationType {
    NSString *url = request.URL.absoluteString;
    if ([url hasPrefix:@"jslog://"]) {
        HBLogDebug(@"po token js %@", YTLPercentUnescape([url substringFromIndex:8]));
        return NO;
    }
    if ([url hasPrefix:@"status://"]) {
        if ([url isEqualToString:@"status://scriptsLoaded"] && self.webViewReadyCallback) {
            self.webViewReady = YES;
            void (^callback)(void) = self.webViewReadyCallback;
            self.webViewReadyCallback = nil;
            callback();
        } else if ([url isEqualToString:@"status://vmReady"] && self.vmReadyCallback) {
            void (^callback)(void) = self.vmReadyCallback;
            self.vmReadyCallback = nil;
            callback();
        } else if ([url isEqualToString:@"status://poReady"]) {
            self.readyToMint = YES;
            self.starting = NO;
            if (self.poReadyCallback)
                self.poReadyCallback();
        }
        return NO;
    }
    if ([url hasPrefix:@"botguard-response://"] && self.botguardResponseCallback) {
        NSString *response = YTLPercentUnescape([url substringFromIndex:20]);
        void (^callback)(NSString *) = self.botguardResponseCallback;
        self.botguardResponseCallback = nil;
        callback(response);
        return NO;
    }
    return YES;
}

- (void)webView:(UIWebView *)webView didFailLoadWithError:(NSError *)error {
    HBLogDebug(@"po token webview error %@", error);
}

@end

#pragma clang diagnostic pop
