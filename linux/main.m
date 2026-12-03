
// 安心加速器 iOS 壳 v10 —— 完整协议版
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <Security/Security.h>
#import <CommonCrypto/CommonCrypto.h>
#import <sys/socket.h>
#import <sys/time.h>
#import <netinet/in.h>
#import <netdb.h>
#import <unistd.h>

static NSString * const kPEM = @"MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAul63dy7ITAg12bwk4mqLo4jk4PuQVMdEDb5KRXTYdcf/LqCEMpv7KzUCGPODwES+jgSO703s2XtxsXKfPYw7MRzLG7Mvk2FKSJ+zNI80fdW6zRNI+Iguihr3JQcb8FKEbHQ3yfijC4ScmoRxjggvJ7ReuHkl0+Fgpgh4hBrX7cAA1kCutTN+WbbnmxmVLUhCNFG7bmXUD/eOjLVpnndky2F8oL6kHID21STHnBpyl6zOKf+uWty4Jwz9sE7XRZeytv+Jxjn/dzNlPDaPyen1ekiN/+dPhV6LJhpmrk+8SLKxmdDMKZKwMBmZEiu4agQsh083IibPDiE0mGIghjYviwIDAQAB";

static NSString * const kDefaultBase = @"https://zz1.qjfifnbotx.top:14215";
static NSString * const kKeyId       = @"client-rsa-prod2-v1";
static NSString * const kChannelCode = @"2d21bee8";
static NSString * const kDistChannel = @"free";
static NSString * const kEmptyHash   = @"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";
static NSString * const kEmbeddedToken = @"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJkZXZpY2VfaWQiOiIyMTA0YmY0NGYzOWJiNDU3IiwiZXhwIjoxNzk2ODgyMjM5LCJpYXQiOjE3OTYyNzc0MzksInVzZXJfaWQiOjk1NDQ5MDgwMzI1NDcyMjU3fQ.773XceZGD5SvTDPGljZjXFKc46jJV4kZvnJKN3KQydc";

static NSMutableArray *gLog = nil;
static void Log(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSLog(@"[ArkNet] %@", s);
    if (!gLog) gLog = [NSMutableArray array];
    [gLog addObject:s];
}
static NSString *LogText(void) { return gLog ? [gLog componentsJoinedByString:@"\n"] : @""; }

#pragma mark - 基础编码

static NSString *B64(NSData *d) { return d ? [d base64EncodedStringWithOptions:0] : @""; }
static NSData *UB64(NSString *s) {
    if (!s) return nil;
    NSMutableString *m = [s mutableCopy];
    [m replaceOccurrencesOfString:@"\n" withString:@"" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"\r" withString:@"" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"\t" withString:@"" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@" " withString:@"" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"-" withString:@"+" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"_" withString:@"/" options:0 range:NSMakeRange(0, m.length)];
    while (m.length % 4 != 0) [m appendString:@"="];
    NSData *d = [[NSData alloc] initWithBase64EncodedString:m options:0];
    if (!d) d = [[NSData alloc] initWithBase64EncodedString:m options:NSDataBase64DecodingIgnoreUnknownCharacters];
    return d;
}
static NSData *SHA256(NSData *d) {
    unsigned char out[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, out);
    return [NSData dataWithBytes:out length:CC_SHA256_DIGEST_LENGTH];
}
static NSString *SHA256Hex(NSData *d) {
    NSData *h = SHA256(d);
    const unsigned char *p = h.bytes;
    NSMutableString *s = [NSMutableString stringWithCapacity:64];
    for (int i = 0; i < 32; i++) [s appendFormat:@"%02x", p[i]];
    return s;
}
static NSData *HMACSHA256(NSData *key, NSData *data) {
    unsigned char out[CC_SHA256_DIGEST_LENGTH];
    CCHmac(kCCHmacAlgSHA256, key.bytes, key.length, data.bytes, data.length, out);
    return [NSData dataWithBytes:out length:CC_SHA256_DIGEST_LENGTH];
}
static NSData *AESECB(NSData *data, NSData *key, BOOL encrypt) {
    size_t outLen = data.length + kCCBlockSizeAES128;
    void *buf = malloc(outLen);
    size_t moved = 0;
    CCCryptorStatus st = CCCrypt(encrypt ? kCCEncrypt : kCCDecrypt, kCCAlgorithmAES, kCCOptionPKCS7Padding | kCCOptionECBMode,
                                 key.bytes, key.length, NULL, data.bytes, data.length, buf, outLen, &moved);
    if (st != kCCSuccess) { free(buf); return nil; }
    return [NSData dataWithBytesNoCopy:buf length:moved freeWhenDone:YES];
}

#pragma mark - RSA

static NSData *DataFromPEM(NSString *pem) {
    NSMutableString *b = [NSMutableString string];
    for (NSString *line in [pem componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"-----"]) continue;
        [b appendString:[line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]];
    }
    return UB64(b);
}

static NSInteger ReadTLV(const uint8_t *p, NSInteger len, NSInteger *cursor, uint8_t *tagOut, NSInteger *bodyLen) {
    NSInteger c = *cursor;
    if (c + 2 > len) return -1;
    uint8_t tag = p[c++];
    uint8_t l = p[c++];
    NSInteger blen = l;
    if (l & 0x80) {
        NSInteger n = l & 0x7f;
        if (c + n > len) return -1;
        blen = 0;
        for (NSInteger i = 0; i < n; i++) blen = (blen << 8) | p[c++];
    }
    if (tagOut) *tagOut = tag;
    if (bodyLen) *bodyLen = blen;
    *cursor = c;
    return 0;
}

static SecKeyRef PublicKeyFromPEM(NSString *pem) {
    NSData *der = DataFromPEM(pem);
    if (!der) return NULL;
    NSInteger cursor = 0, outer = 0;
    uint8_t tag = 0;
    if (ReadTLV(der.bytes, der.length, &cursor, &tag, &outer) != 0 || tag != 0x30) return NULL;
    NSInteger inner = cursor, algLen = 0;
    if (ReadTLV(der.bytes, der.length, &inner, &tag, &algLen) != 0 || tag != 0x30) return NULL;
    inner += algLen;
    uint8_t bitTag = 0; NSInteger bitLen = 0;
    if (ReadTLV(der.bytes, der.length, &inner, &bitTag, &bitLen) != 0 || bitTag != 0x03) return NULL;
    if (inner + bitLen > der.length || bitLen < 2) return NULL;
    const uint8_t *bits = der.bytes + inner;
    if (bits[0] != 0) return NULL;
    NSData *pkcs1 = [NSData dataWithBytes:bits + 1 length:bitLen - 1];
    NSDictionary *attrs = @{ (__bridge id)kSecAttrKeyType: (__bridge id)kSecAttrKeyTypeRSA,
                             (__bridge id)kSecAttrKeyClass: (__bridge id)kSecAttrKeyClassPublic };
    CFErrorRef err = NULL;
    SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)pkcs1, (__bridge CFDictionaryRef)attrs, &err);
    if (err) CFRelease(err);
    return key;
}

static SecKeyRef gPub = NULL;
static SecKeyRef GetPub(void) {
    if (!gPub) gPub = PublicKeyFromPEM(kPEM);
    if (!gPub) Log(@"公钥解析失败");
    return gPub;
}

static NSString *RSAEncryptB64(NSData *plain) {
    SecKeyRef key = GetPub();
    if (!key) return nil;
    CFErrorRef err = NULL;
    CFDataRef out = SecKeyCreateEncryptedData(key, kSecKeyAlgorithmRSAEncryptionPKCS1, (__bridge CFDataRef)plain, &err);
    if (err) { Log(@"RSA 失败: %@", err); CFRelease(err); return nil; }
    NSData *d = (__bridge_transfer NSData *)out;
    return B64(d);
}

#pragma mark - 会话

static NSString *gToken = nil;
static NSString *gDeviceId = nil;
static NSString *gBaseUrl = nil;
static NSString *gConfig = nil;
static NSDictionary *gMe = nil;

static NSString *TokenPath(void) {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"arktoken.txt"];
}
static void SaveToken(NSString *t) { gToken = t; [t writeToFile:TokenPath() atomically:YES encoding:NSUTF8StringEncoding error:NULL]; }
static void LoadToken(void) {
    NSString *s = [NSString stringWithContentsOfFile:TokenPath() encoding:NSUTF8StringEncoding error:NULL];
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    gToken = s.length ? s : kEmbeddedToken;
}

static NSDictionary *JWTClaims(NSString *jwt) {
    NSArray *parts = [jwt componentsSeparatedByString:@"."];
    if (parts.count < 2) return nil;
    NSData *d = UB64(parts[1]);
    if (!d) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL];
    return [obj isKindOfClass:[NSDictionary class]] ? obj : nil;
}

static NSString *DeviceIdForToken(void) {
    if (gDeviceId) return gDeviceId;
    if (gToken) {
        NSDictionary *c = JWTClaims(gToken);
        NSString *d = c[@"device_id"];
        if ([d isKindOfClass:[NSString class]] && d.length) { gDeviceId = d; return d; }
    }
    NSString *uuid = [[[UIDevice currentDevice] identifierForVendor] UUIDString] ?: @"unknown";
    gDeviceId = [uuid stringByReplacingOccurrencesOfString:@"-" withString:@""];
    return gDeviceId;
}

#pragma mark - API

static void ArkCallAsync(NSString *method, NSString *path, NSString *query, NSDictionary *bodyObj, void (^done)(NSInteger status, id json)) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        NSData *K = nil;
        {
            uint8_t kb[32];
            if (SecRandomCopyBytes(kSecRandomDefault, 32, kb) != errSecSuccess) { done(-1, nil); return; }
            K = [NSData dataWithBytes:kb length:32];
        }
        NSString *ts = [NSString stringWithFormat:@"%lld", (long long)[[NSDate date] timeIntervalSince1970]];
        NSString *prefix = [NSString stringWithFormat:@"version=v1; type=1; key=%@; time=%@", B64(K), ts];
        NSString *secret = RSAEncryptB64([prefix dataUsingEncoding:NSUTF8StringEncoding]);
        if (!secret) { done(-1, nil); return; }

        NSString *bodyStr = @"";
        NSData *bodyData = nil;
        if (bodyObj) {
            NSData *plain = [NSJSONSerialization dataWithJSONObject:bodyObj options:0 error:NULL];
            NSData *enc = AESECB(plain, K, YES);
            bodyStr = B64(enc);
            bodyData = [bodyStr dataUsingEncoding:NSUTF8StringEncoding];
        }
        NSString *bodyHash = bodyStr.length ? SHA256Hex(bodyData) : kEmptyHash;
        NSString *payload = [NSString stringWithFormat:@"%@\n%@\n%@\n%@\n%@", ts, method, path, query ?: @"", bodyHash];
        NSString *sig = B64(HMACSHA256(K, [payload dataUsingEncoding:NSUTF8StringEncoding]));

        NSString *base = gBaseUrl ?: kDefaultBase;
        NSString *urlStr = [base stringByAppendingString:path];
        if (query.length) urlStr = [urlStr stringByAppendingFormat:@"?%@", query];
        NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlStr]];
        req.HTTPMethod = method;
        req.timeoutInterval = 25;
        [req setValue:@"application/json; charset=utf-8" forHTTPHeaderField:@"Content-Type"];
        [req setValue:@"application/json" forHTTPHeaderField:@"Accept"];
        [req setValue:@"okhttp/4.12.0" forHTTPHeaderField:@"user-agent"];
        [req setValue:kChannelCode forHTTPHeaderField:@"channel-code"];
        [req setValue:kDistChannel forHTTPHeaderField:@"distribution-channel"];
        [req setValue:@"android" forHTTPHeaderField:@"platform"];
        [req setValue:DeviceIdForToken() forHTTPHeaderField:@"device-id"];
        [req setValue:@"2206123SC" forHTTPHeaderField:@"model"];
        [req setValue:@"zh-CN" forHTTPHeaderField:@"locale"];
        [req setValue:@"Asia/Shanghai" forHTTPHeaderField:@"timezone"];
        [req setValue:[NSString stringWithFormat:@"key=%@; secret=%@; signature=%@", kKeyId, secret, sig] forHTTPHeaderField:@"X-Content-Security"];
        if (gToken.length) [req setValue:[@"Bearer " stringByAppendingString:gToken] forHTTPHeaderField:@"Authorization"];
        if (bodyData) req.HTTPBody = bodyData;

        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];
        __block BOOL finished = NO;
        __block NSInteger code = -1;
        __block id result = nil;
        NSURLSessionDataTask *task = [sess dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
            code = [(NSHTTPURLResponse *)resp statusCode];
            if (err) Log(@"网络错误: %@", err.localizedDescription);
            result = data;
            finished = YES;
        }];
        [task resume];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:30];
        while (!finished && [deadline timeIntervalSinceNow] > 0) { [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
        [sess finishTasksAndInvalidate];

        if (!result) { done(code, nil); return; }
        NSString *text = [[NSString alloc] initWithData:result encoding:NSUTF8StringEncoding];
        text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSData *raw = UB64(text);
        id json = nil;
        if (raw) {
            NSData *dec = AESECB(raw, K, NO);
            if (dec) json = [NSJSONSerialization JSONObjectWithData:dec options:0 error:NULL];
        }
        if (!json) json = [NSJSONSerialization JSONObjectWithData:result options:0 error:NULL];
        done(code, json);
    });
}

#pragma mark - 配置生成

static NSDictionary *OutboundFor(NSDictionary *node, NSDictionary *conn) {
    NSString *tag = node[@"name"] ?: node[@"ingress"] ?: @"node";
    NSString *serverName = conn[@"tlsServerName"] ?: conn[@"ingress"] ?: node[@"ingress"];
    return @{
        @"type": @"anytls",
        @"tag": tag,
        @"server": conn[@"ingress"] ?: node[@"ingress"],
        @"server_port": @([conn[@"listenPort"] intValue] ?: 10022),
        @"password": conn[@"password"] ?: @"",
        @"idle_session_check_interval": @"15s",
        @"idle_session_timeout": @"20s",
        @"min_idle_session": @1,
        @"tls": @{ @"enabled": @YES, @"server_name": serverName, @"alpn": @[@"h2"] }
    };
}

static NSString *BuildSingBoxMulti(NSArray *outs, NSArray *tags) {
    NSMutableArray *all = [NSMutableArray array];
    [all addObject:@{ @"type": @"urltest", @"tag": @"auto", @"outbounds": tags,
                      @"url": @"http://cp.cloudflare.com/generate_204",
                      @"interval": @"30s", @"tolerance": @80 }];
    [all addObjectsFromArray:outs];
    [all addObject:@{ @"type": @"direct", @"tag": @"direct" }];
    [all addObject:@{ @"type": @"block", @"tag": @"block" }];
    NSDictionary *cfg = @{
        @"log": @{ @"level": @"warn", @"timestamp": @YES },
        @"dns": @{
            @"servers": @[
                @{ @"type": @"local", @"tag": @"dns-local" },
                @{ @"type": @"https", @"tag": @"dns-remote", @"server": @"1.1.1.1", @"server_port": @443,
                   @"path": @"/dns-query", @"detour": @"auto",
                   @"tls": @{ @"enabled": @YES, @"server_name": @"cloudflare-dns.com" } }
            ],
            @"rules": @[],
            @"final": @"dns-remote"
        },
        @"inbounds": @[ @{ @"type": @"tun", @"tag": @"tun-in", @"address": @[@"172.19.0.1/30"], @"mtu": @1400,
                           @"auto_route": @YES, @"strict_route": @NO, @"stack": @"gvisor" } ],
        @"outbounds": all,
        @"route": @{ @"rules": @[ @{ @"action": @"sniff" },
                                  @{ @"protocol": @"dns", @"action": @"hijack-dns" },
                                  @{ @"ip_is_private": @YES, @"outbound": @"direct" } ],
                     @"final": @"auto", @"auto_detect_interface": @YES,
                     @"default_domain_resolver": @{ @"server": @"dns-local" } },
        @"experimental": @{ @"cache_file": @{ @"enabled": @YES } }
    };
    NSData *d = [NSJSONSerialization dataWithJSONObject:cfg options:NSJSONWritingPrettyPrinted error:NULL];
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

static NSString *BuildSingBox(NSDictionary *node, NSDictionary *conn) {
    NSString *tag = node[@"name"] ?: @"美国节点";
    NSString *serverName = conn[@"tlsServerName"] ?: conn[@"ingress"] ?: node[@"ingress"];
    NSDictionary *out = @{
        @"type": @"anytls",
        @"tag": tag,
        @"server": conn[@"ingress"] ?: node[@"ingress"],
        @"server_port": @([conn[@"listenPort"] intValue] ?: 10020),
        @"password": conn[@"password"] ?: @"",
        @"idle_session_check_interval": @"15s",
        @"idle_session_timeout": @"20s",
        @"min_idle_session": @1,
        @"tls": @{ @"enabled": @YES, @"server_name": serverName, @"alpn": @[@"h2"] }
    };
    NSDictionary *cfg = @{
        @"log": @{ @"level": @"warn", @"timestamp": @YES },
        @"dns": @{
            @"servers": @[
                @{ @"type": @"local", @"tag": @"dns-local" },
                @{ @"type": @"https", @"tag": @"dns-remote", @"server": @"1.1.1.1", @"server_port": @443,
                   @"path": @"/dns-query", @"detour": @"auto",
                   @"tls": @{ @"enabled": @YES, @"server_name": @"cloudflare-dns.com" } }
            ],
            @"rules": @[],
            @"final": @"dns-remote"
        },
        @"inbounds": @[ @{ @"type": @"tun", @"tag": @"tun-in", @"address": @[@"172.19.0.1/30"], @"mtu": @1400,
                           @"auto_route": @YES, @"strict_route": @NO, @"stack": @"gvisor" } ],
        @"outbounds": @[ @{ @"type": @"urltest", @"tag": @"auto", @"outbounds": @[ tag ],
                             @"url": @"http://cp.cloudflare.com/generate_204",
                             @"interval": @"20s", @"tolerance": @50 },
                          out, @{ @"type": @"direct", @"tag": @"direct" }, @{ @"type": @"block", @"tag": @"block" } ],
        @"route": @{ @"rules": @[ @{ @"action": @"sniff" }, @{ @"protocol": @"dns", @"action": @"hijack-dns" },
                                  @{ @"ip_is_private": @YES, @"outbound": @"direct" } ],
                     @"final": @"auto", @"auto_detect_interface": @YES, @"default_domain_resolver": @{ @"server": @"dns-local" } },
        @"experimental": @{ @"cache_file": @{ @"enabled": @YES } }
    };
    NSData *d = [NSJSONSerialization dataWithJSONObject:cfg options:NSJSONWritingPrettyPrinted error:NULL];
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
}

#pragma mark - 节点页


#pragma mark - 带宽测试

@interface SpeedTester : NSObject <NSURLSessionDataDelegate>
@property (nonatomic) NSTimeInterval start;
@property (nonatomic) long long bytes;
@property (nonatomic, copy) void (^done)(double mbps);
@property (nonatomic, strong) NSURLSession *sess;
@end

@implementation SpeedTester

- (void)start:(void (^)(double))cb {
    self.done = cb;
    self.bytes = 0;
    self.start = [NSDate date].timeIntervalSince1970;
    NSURLSessionConfiguration *c = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    c.timeoutIntervalForRequest = 30;
    self.sess = [NSURLSession sessionWithConfiguration:c delegate:self delegateQueue:nil];
    NSURL *u = [NSURL URLWithString:@"https://speed.cloudflare.com/__down?bytes=100000000"];
    [[self.sess dataTaskWithURL:u] resume];
    __weak SpeedTester *ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [ws finish];
    });
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    self.bytes += data.length;
}

- (void)finish {
    [self.sess invalidateAndCancel];
    double dt = [NSDate date].timeIntervalSince1970 - self.start;
    double mbps = dt > 0.5 ? self.bytes * 8.0 / dt / 1e6 : 0;
    if (self.done) { self.done(mbps); self.done = nil; }
}

@end

@interface NodesViewController : UITableViewController <UIAlertViewDelegate>
@property (nonatomic, strong) NSMutableArray *nodes;
@property (nonatomic, strong) NSDictionary *connected;
@property (nonatomic, strong) NSMutableDictionary *latency;
@property (nonatomic, copy) NSString *status;
@end

@implementation NodesViewController

- (instancetype)init {
    self = [super initWithStyle:UITableViewStyleGrouped];
    _nodes = [NSMutableArray array];
    _latency = [NSMutableDictionary dictionary];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"安心加速器";
    LoadToken();
    [self autoRenew:NO];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"日志" style:UIBarButtonItemStylePlain target:self action:@selector(showLog)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"刷新" style:UIBarButtonItemStylePlain target:self action:@selector(refresh)];
    if (gToken.length) [self loadMe];
}

- (void)alert:(NSString *)t {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:t preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)showLog {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"日志" message:LogText() preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)autoRenew:(BOOL)force {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    NSString *u = [ud stringForKey:@"ark_user"];
    NSString *p = [ud stringForKey:@"ark_pass"];
    if (!u.length || !p.length) { if (force) [self alert:@"先登录一次,后面才能自动续签"]; return; }
    long long exp = 0;
    if (gToken.length) { NSDictionary *c = JWTClaims(gToken); exp = [c[@"exp"] longLongValue]; }
    long long now = (long long)[[NSDate date] timeIntervalSince1970];
    if (!force && exp > now + 43200) return;
    Log(@"续签中: %@", u);
    NSDictionary *body = @{ @"identifier": u, @"password": p };
    __weak NodesViewController *ws = self;
    ArkCallAsync(@"POST", @"/api/v1/auth/login", @"", body, ^(NSInteger status, id json) {
        dispatch_async(dispatch_get_main_queue(), ^{
            id data = [json isKindOfClass:[NSDictionary class]] ? json[@"data"] : nil;
            NSString *tok = [data isKindOfClass:[NSDictionary class]] ? data[@"token"] : nil;
            if ([tok isKindOfClass:[NSString class]] && [tok length]) {
                SaveToken(tok); gDeviceId = nil;
                NSDictionary *c = JWTClaims(tok);
                long long e = [c[@"exp"] longLongValue];
                NSDateFormatter *f = [[NSDateFormatter alloc] init];
                f.dateFormat = @"yyyy-MM-dd HH:mm";
                NSString *ds = [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:e]];
                Log(@"续签成功,到期 %@", ds);
                if (force) [ws alert:[NSString stringWithFormat:@"续签成功,到期 %@", ds]];
                [ws loadMe];
            } else {
                Log(@"续签失败: %@", json);
                if (force) [ws alert:[NSString stringWithFormat:@"续签失败: %@", json]];
            }
        });
    });
}

- (void)loadMe {
    ArkCallAsync(@"GET", @"/api/v1/users/me", [NSString stringWithFormat:@"channelCode=%@", kChannelCode], nil, ^(NSInteger status, id json) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([json isKindOfClass:[NSDictionary class]] && [json[@"code"] intValue] == 0) {
                gMe = json[@"data"][@"user"];
                Log(@"用户: %@", gMe[@"username"]);
                [self fetchNodes];
            } else {
                Log(@"token 无效: %@", json);
                [self.tableView reloadData];
            }
        });
    });
}

- (void)refresh {
    [self.tableView reloadData];
}

- (void)pasteToken {
    NSString *s = [UIPasteboard generalPasteboard].string;
    if (!s.length) { [self alert:@"剪贴板是空的"]; return; }
    NSArray *comps = [s componentsSeparatedByString:@"."];
    if (comps.count < 3) { [self alert:@"这不是一个 JWT。\n从安卓的 mmkv.default 里抓 token 再复制过来。"]; return; }
    SaveToken([[s componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] componentsJoinedByString:@""]);
    gDeviceId = nil;
    [self loadMe];
}

- (void)doLogin {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"登录" message:@"输入安心加速器账号密码" preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"账号"; }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"密码"; tf.secureTextEntry = YES; }];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"登录" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *u = a.textFields[0].text;
        NSString *p = a.textFields[1].text;
        if (!u.length || !p.length) return;
        NSDictionary *body = @{ @"identifier": u, @"password": p };
        ArkCallAsync(@"POST", @"/api/v1/auth/login", @"", body, ^(NSInteger status, id json) {
            dispatch_async(dispatch_get_main_queue(), ^{
                NSString *tok = nil;
                if ([json isKindOfClass:[NSDictionary class]]) {
                    id data = json[@"data"];
                    if ([data isKindOfClass:[NSDictionary class]]) tok = data[@"token"] ?: data[@"accessToken"];
                    if ([tok isKindOfClass:[NSString class]] && [tok length]) {
                        SaveToken(tok); gDeviceId = nil;
                        [[NSUserDefaults standardUserDefaults] setObject:u forKey:@"ark_user"];
                        [[NSUserDefaults standardUserDefaults] setObject:p forKey:@"ark_pass"];
                        Log(@"登录成功");
                        [self loadMe];
                        return;
                    }
                }
                Log(@"登录返回: %@", json);
                [self alert:[NSString stringWithFormat:@"登录未成功(%ld)。\n可用「粘贴 Token」方式。", (long)status]];
            });
        });
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)fetchNodes {
    if (!gToken.length) { [self alert:@"先登录或粘贴 token"]; return; }
    [self alert:@"正在拉取节点…"];
    ArkCallAsync(@"GET", @"/api/v1/nodes", [NSString stringWithFormat:@"nodeType=free&channelCode=%@", kChannelCode], nil, ^(NSInteger status, id json) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSMutableArray *list = [NSMutableArray array];
            if ([json isKindOfClass:[NSDictionary class]] && json[@"data"]) {
                NSArray *groups = json[@"data"][@"groups"];
                for (NSDictionary *g in groups) {
                    NSArray *ns = g[@"nodes"];
                    if ([ns isKindOfClass:[NSArray class]]) [list addObjectsFromArray:ns];
                }
            }
            self.nodes = list;
            Log(@"节点数: %lu", (unsigned long)list.count);
            [self.tableView reloadData];
            [self measureAll];
        });
    });
}

- (void)resortNodes {
    if (!self.nodes.count) return;
    NSMutableArray *sorted = [self.nodes mutableCopy];
    [sorted sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSNumber *ma = self.latency[a[@"nodeId"]] ?: @9999;
        NSNumber *mb = self.latency[b[@"nodeId"]] ?: @9999;
        return [ma compare:mb];
    }];
    self.nodes = sorted;
}

- (NSDictionary *)fastestNode {
    NSDictionary *best = nil; double bestMs = 1e9;
    for (NSDictionary *n in self.nodes) {
        NSNumber *ms = self.latency[n[@"nodeId"]];
        double v = ms ? ms.doubleValue : 9999;
        if (v < bestMs) { bestMs = v; best = n; }
    }
    return best ?: self.nodes.firstObject;
}

- (void)measureAll {
    __block NSInteger finished = 0;
    for (NSDictionary *n in self.nodes) {
        NSString *ingress = n[@"ingress"]; int port = [n[@"testPort"] intValue];
        if (!ingress.length || !port) continue;
        id key = n[@"nodeId"];
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            NSTimeInterval t0 = [NSDate date].timeIntervalSince1970;
            int fd = socket(AF_INET, SOCK_STREAM, 0);
            struct timeval tv; tv.tv_sec = 3; tv.tv_usec = 0;
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
            struct sockaddr_in addr; memset(&addr, 0, sizeof(addr));
            addr.sin_family = AF_INET; addr.sin_port = htons(port);
            struct hostent *he = gethostbyname([ingress UTF8String]);
            BOOL ok = NO;
            if (he) {
                memcpy(&addr.sin_addr, he->h_addr_list[0], he->h_length);
                ok = (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) == 0);
            }
            close(fd);
            NSTimeInterval ms = ok ? ([NSDate date].timeIntervalSince1970 - t0) * 1000 : 9999;
            dispatch_async(dispatch_get_main_queue(), ^{
                self.latency[key] = @(ms);
                if (finished++ % 4 == 3) { [self resortNodes]; [self.tableView reloadData]; }
                [self.tableView reloadData];
            });
        });
    }
}

- (void)connectNode:(NSDictionary *)n {
    [self alert:[NSString stringWithFormat:@"正在连接 %@ ...", n[@"name"]]];
    NSDictionary *body = @{ @"nodeId": n[@"nodeId"] };
    __weak NodesViewController *weakSelf = self;
    ArkCallAsync(@"POST", @"/api/v1/nodes/connect", @"", body, ^(NSInteger status, id json) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf handleConnect:json node:n];
        });
    });
}

- (void)handleConnect:(id)json node:(NSDictionary *)n {
    if ([json isKindOfClass:[NSDictionary class]] && [json[@"code"] intValue] == 0) {
        self.connected = json[@"data"];
        gConfig = BuildSingBox(n, self.connected);
        Log(@"session password: %@", self.connected[@"password"]);
        [self.tableView reloadData];
        [self alert:[NSString stringWithFormat:@"已连接 %@,去「配置」分享", n[@"name"]]];
    } else {
        Log(@"connect failed: %@", json);
        [self alert:@"连接失败,看日志"];
    }
}

- (void)testBandwidth {
    [self alert:@"正在测速(8 秒)…
提示:只有 sing-box 已连上才测的是节点带宽,否则测的是直连"];
    __weak NodesViewController *ws = self;
    SpeedTester *st = [[SpeedTester alloc] init];
    [st start:^(double mbps) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [ws alert:[NSString stringWithFormat:@"当前线路:%.1f Mbps(约 %.0f 兆带宽)", mbps, mbps]];
        });
    }];
}

- (void)buildOptimizedConfig {
    if (!self.nodes.count) { [self alert:@"先点刷新拉取节点"]; return; }
    NSMutableArray *fast = [NSMutableArray array];
    for (NSDictionary *n in self.nodes) {
        NSString *nm = n[@"name"] ?: @"";
        if ([nm containsString:@"D"]) [fast addObject:n];
    }
    if (!fast.count) { [self alert:@"没有 D 系列节点"]; return; }
    [self alert:[NSString stringWithFormat:@"正在为 %lu 个 D 系列节点申请会话…", (unsigned long)fast.count]];
    NSMutableArray *outs = [NSMutableArray array];
    NSMutableArray *tags = [NSMutableArray array];
    [self collectNodes:fast index:0 outs:outs tags:tags];
}

- (void)buildAutoConfig {
    if (!self.nodes.count) { [self alert:@"先点刷新拉取节点"]; return; }
    [self alert:[NSString stringWithFormat:@"正在为 %lu 个节点申请会话…", (unsigned long)self.nodes.count]];
    NSMutableArray *outs = [NSMutableArray array];
    NSMutableArray *tags = [NSMutableArray array];
    [self collectNodes:self.nodes index:0 outs:outs tags:tags];
}

- (void)collectNodes:(NSArray *)nodes index:(NSUInteger)i outs:(NSMutableArray *)outs tags:(NSMutableArray *)tags {
    __weak NodesViewController *ws = self;
    if (i >= nodes.count) {
        gConfig = BuildSingBoxMulti(outs, tags);
        Log(@"自动配置: %lu 个节点", (unsigned long)tags.count);
        [self.tableView reloadData];
        [self alert:[NSString stringWithFormat:@"已生成 %lu 个节点的自动配置,去「分享配置文件」导入", (unsigned long)tags.count]];
        return;
    }
    NSDictionary *n = nodes[i];
    ArkCallAsync(@"POST", @"/api/v1/nodes/connect", @"", @{ @"nodeId": n[@"nodeId"] }, ^(NSInteger status, id json) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([json isKindOfClass:[NSDictionary class]] && [json[@"code"] intValue] == 0) {
                [outs addObject:OutboundFor(n, json[@"data"])];
                [tags addObject:(n[@"name"] ?: n[@"ingress"])];
            }
            [ws collectNodes:nodes index:i + 1 outs:outs tags:tags];
        });
    });
}

- (void)shareConfig {
    if (!gConfig.length) { [self alert:@"先选一个节点连接"]; return; }
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"AntiAccel-ios.json"];
    [gConfig writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    vc.popoverPresentationController.sourceView = self.view;
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)copyConfig {
    if (!gConfig.length) { [self alert:@"先选一个节点连接"]; return; }
    [UIPasteboard generalPasteboard].string = gConfig;
    [self alert:@"配置已复制，粘到 sing-box 里导入"];
}

- (void)openSingBox {
    NSURL *u = [NSURL URLWithString:@"sing-box://"];
    [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:^(BOOL ok) {
        if (!ok) dispatch_async(dispatch_get_main_queue(), ^{ [self alert:@"没装 sing-box"]; });
    }];
}

#pragma mark 表格

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) return @"账号";
    if (section == 1) return [NSString stringWithFormat:@"节点 (%lu)", (unsigned long)self.nodes.count];
    return @"配置";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 4;
    if (section == 1) return self.nodes.count ? self.nodes.count + 1 : 1;
    return 6;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (indexPath.section == 0) {
        NSArray *t = @[@"登录", @"粘贴 Token", @"续签 Token", @"清除 Token"];
        NSArray *s = @[gMe[@"username"] ?: @"账号密码登录", gToken.length ? @"已保存 token" : @"从剪贴板导入 JWT", @"用保存的账号密码换新 token", @"退出登录"];
        cell.textLabel.text = t[indexPath.row];
        cell.detailTextLabel.text = s[indexPath.row];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (indexPath.section == 1) {
        if (self.nodes.count && indexPath.row == 0) {
            NSDictionary *f = [self fastestNode];
            NSNumber *fms = self.latency[f[@"nodeId"]];
            cell.textLabel.text = [NSString stringWithFormat:@"智能选择  %@  %@", f[@"name"], (fms && fms.intValue < 9999) ? [NSString stringWithFormat:@"%dms", fms.intValue] : @"…"];
            cell.detailTextLabel.text = @"一键连最快的节点";
        } else if (!self.nodes.count) {
            cell.textLabel.text = gToken.length ? @"点右上角「刷新」拉取节点" : @"先登录/粘贴 token";
        } else {
            NSDictionary *n = self.nodes[indexPath.row - 1];
            id key = n[@"nodeId"];
            NSNumber *ms = self.latency[key];
            cell.textLabel.text = [NSString stringWithFormat:@"%@  %@", ([(n[@"name"] ?: @"") containsString:@"D"] ? [@"★" stringByAppendingString:(n[@"name"] ?: @"")] : (n[@"name"] ?: @"")), ms ? (ms.intValue >= 9999 ? @"超时" : [NSString stringWithFormat:@"%dms", ms.intValue]) : @"…"];
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@  出口 %@", n[@"ingress"], n[@"publicIp"]];
            if (self.connected && [self.connected[@"ingress"] isEqual:n[@"ingress"]]) cell.accessoryType = UITableViewCellAccessoryCheckmark;
        }
    } else {
        NSArray *t = @[@"生成并复制配置(单节点)", @"生成全节点自动配置(16)", @"生成优选配置(D系列)", @"测当前线路带宽", @"分享配置文件", @"打开 sing-box"];
        cell.textLabel.text = t[indexPath.row];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        if (indexPath.row == 0) [self doLogin];
        else if (indexPath.row == 1) [self pasteToken];
        else if (indexPath.row == 2) [self autoRenew:YES];
        else { SaveToken(@""); gMe = nil; gToken = nil; self.nodes = [NSMutableArray array]; [self.tableView reloadData]; }
    } else if (indexPath.section == 1) {
        if (self.nodes.count) {
            if (indexPath.row == 0) [self connectNode:[self fastestNode]];
            else [self connectNode:self.nodes[indexPath.row - 1]];
        }
        else [self fetchNodes];
    } else {
        if (indexPath.row == 0) { if (!gConfig.length) [self connectNode:self.nodes.firstObject]; else [self copyConfig]; }
        else if (indexPath.row == 1) [self buildAutoConfig];
        else if (indexPath.row == 2) [self buildOptimizedConfig];
        else if (indexPath.row == 3) [self testBandwidth];
        else if (indexPath.row == 4) [self shareConfig];
        else [self openSingBox];
    }
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    NodesViewController *vc = [[NodesViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
