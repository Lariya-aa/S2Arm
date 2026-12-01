#import "cheat_panel.h"
#import "../ios/cheats_parse.h"
#import "../runtime/include/s2a_ui_text.h"

static NSString *label(NSString *zh, NSString *en) { return s2a_ui_zh() ? zh : en; }

static NSString *readText(NSURL *url, NSError **error) {
    return [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:error];
}

static NSMutableSet *enabledEntries(NSURL *dir, NSError **error) {
    NSError *failure = nil;
    NSString *text = readText([dir URLByAppendingPathComponent:@"enabled.txt"], &failure);
    if (!text && !(failure.code == NSFileReadNoSuchFileError && [failure.domain isEqual:NSCocoaErrorDomain])) {
        if (error) *error = failure;
        return nil;
    }
    NSMutableSet *entries = [NSMutableSet set];
    for (NSString *key in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
        if (key.length) [entries addObject:key];
    return entries;
}

static NSString *fileBuild(NSString *name, NSString *text) {
    NSString *first = [[text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
    NSRange marker = [first rangeOfString:@"BID=" options:NSCaseInsensitiveSearch];
    NSString *candidate = marker.location == NSNotFound ? [name componentsSeparatedByString:@"."].firstObject
                                                        : [first substringFromIndex:NSMaxRange(marker)];
    if (candidate.length < 16 || (marker.location == NSNotFound && candidate.length != 16)) return nil;
    NSString *bid = [[candidate substringToIndex:16] uppercaseString];
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEF"] invertedSet];
    return [bid rangeOfCharacterFromSet:invalid].location == NSNotFound ? bid : nil;
}

@interface S2ACheatPanel () <NSTableViewDataSource, NSTableViewDelegate>
@end
@implementation S2ACheatPanel {
    NSURL *_dir;
    NSString *_bid;
    NSArray<NSDictionary *> *_rows;
    NSDictionary *_statuses;
    NSSet *_enabled;
    NSTableView *_table;
    NSTextField *_message;
    NSTimer *_timer;
    NSInteger _heldDirection;
    NSTimeInterval _heldSince, _nextMove;
    void (^_close)(void);
}

- (instancetype)initWithDirectory:(NSURL *)directory titleID:(uint64_t)titleID buildID:(NSString *)buildID close:(void (^)(void))close {
    if (!(self = [super initWithFrame:NSZeroRect])) return nil;
    _dir = directory;
    _bid = buildID.uppercaseString;
    _close = [close copy];
    self.material = NSVisualEffectMaterialHUDWindow;
    self.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    self.state = NSVisualEffectStateActive;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 10;
    self.layer.masksToBounds = YES;
    self.accessibilityIdentifier = @"cheats.panel";

    NSTextField *title = [NSTextField labelWithString:label(@"金手指", @"Cheats")];
    title.font = [NSFont boldSystemFontOfSize:16];
    NSButton *dismiss = [NSButton buttonWithTitle:label(@"关闭", @"Close") target:self action:@selector(closePanel:)];
    dismiss.refusesFirstResponder = YES;
    NSString *identity = [NSString stringWithFormat:@"%016llX   %@", (unsigned long long)titleID, _bid];
    NSTextField *version = [NSTextField labelWithString:identity];
    version.font = [NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightRegular];
    _message = [NSTextField labelWithString:@""];
    _message.lineBreakMode = NSLineBreakByTruncatingTail;

    _table = [NSTableView new];
    _table.headerView = nil;
    _table.rowHeight = 27;
    _table.style = NSTableViewStylePlain;
    _table.dataSource = self;
    _table.delegate = self;
    _table.accessibilityIdentifier = @"cheats.list";
    NSTableColumn *entry = [[NSTableColumn alloc] initWithIdentifier:@"entry"];
    entry.resizingMask = NSTableColumnAutoresizingMask;
    entry.width = 290;
    [_table addTableColumn:entry];
    NSTableColumn *status = [[NSTableColumn alloc] initWithIdentifier:@"status"];
    status.width = 125; status.resizingMask = NSTableColumnNoResizing;
    [_table addTableColumn:status];
    NSScrollView *scroll = [NSScrollView new];
    scroll.hasVerticalScroller = YES;
    scroll.documentView = _table;
    for (NSView *v in @[title, dismiss, version, scroll, _message]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
        [title.topAnchor constraintEqualToAnchor:self.topAnchor constant:12],
        [dismiss.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10],
        [dismiss.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [version.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [version.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:4],
        [scroll.topAnchor constraintEqualToAnchor:version.bottomAnchor constant:8],
        [scroll.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_message.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [_message.trailingAnchor constraintEqualToAnchor:dismiss.trailingAnchor],
        [_message.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:4],
        [_message.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6]
    ]];
    [self loadEntries];
    [self refreshStatus];
    [self moveBy:1];
    return self;
}

- (void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    [_timer invalidate]; _timer = nil;
    if (!self.superview) return;
    __weak S2ACheatPanel *weakSelf = self;
    _timer = [NSTimer timerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *t) { [weakSelf refreshStatus]; }];
    [[NSRunLoop mainRunLoop] addTimer:_timer forMode:NSRunLoopCommonModes];
}
- (void)handleKeyDown:(NSEvent *)event {
    switch (event.keyCode) {
        case 53: [self closePanel:nil]; break;
        case 126: [self moveBy:-1]; break;
        case 125: [self moveBy:1]; break;
        case 36: case 49: if (!event.isARepeat) [self toggleSelection]; break;
    }
}
- (void)closePanel:(id)sender { _close(); }

- (void)loadEntries {
    NSMutableArray *rows = [NSMutableArray array];
    NSError *error = nil;
    NSArray *files = _dir ? [NSFileManager.defaultManager contentsOfDirectoryAtPath:_dir.path error:&error] : nil;
    for (NSString *file in [files sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if (![file.pathExtension.lowercaseString isEqual:@"txt"] || [file hasPrefix:@"_"] || [file hasPrefix:@"."] ||
            [file isEqual:@"enabled.txt"] || [file isEqual:@"status.txt"]) continue;
        NSString *text = readText([_dir URLByAppendingPathComponent:file], NULL);
        if (!text) continue;
        NSString *want = fileBuild(file, text);
        BOOL mismatch = want && _bid.length && ![_bid hasPrefix:want];
        NSArray *entries = s2a_cheats_parse(text);
        if (!entries.count) continue;
        [rows addObject:@{@"label": file}];
        NSMutableSet *seen = [NSMutableSet set];
        for (NSDictionary *entry in entries) {
            if ([entry[@"master"] boolValue]) continue;
            NSString *name = entry[@"name"];
            NSInteger folder = [entry[@"folder"] integerValue];
            if (folder == 1) [rows addObject:@{@"label": name}];
            if (folder || [seen containsObject:name]) continue;
            [seen addObject:name];
            [rows addObject:@{@"label": name, @"key": [NSString stringWithFormat:@"%@/%@", file, name], @"mismatch": @(mismatch)}];
        }
    }
    _rows = rows;
    [_table reloadData];
    if (error) _message.stringValue = error.localizedDescription;
    else if (!rows.count) _message.stringValue = label(@"这款游戏没有金手指条目", @"No cheats for this game");
}

- (void)refreshStatus {
    if (!_dir) return;
    NSSet *enabled = enabledEntries(_dir, NULL) ?: [NSSet set];
    NSMutableDictionary *status = [NSMutableDictionary dictionary];
    NSString *text = readText([_dir URLByAppendingPathComponent:@"status.txt"], NULL);
    for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSRange tab = [line rangeOfString:@"\t"];
        if (tab.location != NSNotFound) status[[line substringToIndex:tab.location]] = [line substringFromIndex:NSMaxRange(tab)];
    }
    if ([_enabled isEqual:enabled] && [_statuses isEqual:status]) return;
    NSMutableIndexSet *changed = [NSMutableIndexSet indexSet];
    for (NSUInteger n = 0; n < _rows.count; n++) {
        NSString *key = _rows[n][@"key"];
        if (!key) continue;
        NSString *before = _statuses[key], *after = status[key];
        if ([_enabled containsObject:key] != [enabled containsObject:key] ||
            (before != after && ![before isEqual:after])) [changed addIndex:n];
    }
    _enabled = enabled; _statuses = status;
    if (changed.count) [_table reloadDataForRowIndexes:changed
        columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, _table.numberOfColumns)]];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return _rows.count; }
- (BOOL)tableView:(NSTableView *)table shouldSelectRow:(NSInteger)row { return _rows[row][@"key"] != nil; }
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)n {
    NSDictionary *row = _rows[n];
    NSString *key = row[@"key"];
    BOOL on = key && [_enabled containsObject:key];
    BOOL mismatch = [row[@"mismatch"] boolValue];
    if ([column.identifier isEqual:@"status"]) {
        NSString *state = key ? _statuses[key] : nil;
        if (mismatch) state = label(@"版本不符", @"Build mismatch");
        else if (on && (!state || [state isEqual:@"关"])) state = label(@"等待重载", @"Waiting for reload");
        else if (key && !state) state = label(@"未开启", @"Off");
        return [NSTextField labelWithString:state ?: @""];
    }
    if (!key) {
        NSTextField *header = [NSTextField labelWithString:row[@"label"]];
        header.font = [NSFont boldSystemFontOfSize:12]; header.toolTip = header.stringValue;
        return header;
    }
    NSButton *button = [NSButton checkboxWithTitle:row[@"label"] target:self action:@selector(toggleRow:)];
    button.state = on ? NSControlStateValueOn : NSControlStateValueOff;
    button.enabled = on || !mismatch;
    button.tag = n; button.refusesFirstResponder = YES;
    button.lineBreakMode = NSLineBreakByTruncatingTail; button.toolTip = row[@"label"];
    return button;
}
- (void)navigateHeld:(NSInteger)direction atTime:(NSTimeInterval)now {
    if (direction != _heldDirection) {
        _heldDirection = direction;
        _heldSince = now;
        _nextMove = now + 0.26;
    } else {
        if (!direction || now < _nextMove) return;
        _nextMove = now + (now - _heldSince < 1.0 ? 0.065 : 0.035);
    }
    if (direction) [self moveBy:direction];
}
- (void)moveBy:(NSInteger)delta {
    NSInteger n = _table.selectedRow;
    if (n < 0 && delta < 0) n = _rows.count;
    for (n += delta; n >= 0 && n < (NSInteger)_rows.count; n += delta) {
        if (!_rows[n][@"key"]) continue;
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:n] byExtendingSelection:NO];
        [_table scrollRowToVisible:n]; return;
    }
}
- (void)toggleRow:(NSButton *)button {
    [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:button.tag] byExtendingSelection:NO];
    [self toggleSelection];
}
- (void)toggleSelection {
    NSInteger n = _table.selectedRow;
    if (n < 0 || n >= (NSInteger)_rows.count) return;
    NSDictionary *row = _rows[n];
    NSString *key = row[@"key"];
    if (!key) return;
    NSError *error = nil;
    NSMutableSet *entries = enabledEntries(_dir, &error);
    if (entries) {
        if ([entries containsObject:key]) [entries removeObject:key];
        else if ([row[@"mismatch"] boolValue]) return;
        else [entries addObject:key];
        NSString *body = [[[entries allObjects] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"\n"];
        if (body.length) body = [body stringByAppendingString:@"\n"];
        [body writeToURL:[_dir URLByAppendingPathComponent:@"enabled.txt"] atomically:YES encoding:NSUTF8StringEncoding error:&error];
    }
    _message.stringValue = error.localizedDescription ?: @"";
    [self refreshStatus];
}
@end
