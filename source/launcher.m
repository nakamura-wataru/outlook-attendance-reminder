#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#include <fcntl.h>
#include <unistd.h>
#import "reminder-artwork.h"
#import "meeting-reminders.h"
@interface ReminderCard : NSView
@property BOOL canvas;
@property BOOL accent;
@end
@implementation ReminderCard
- (void)drawRect:(NSRect)dirtyRect {
    [ReminderColor(self.canvas ? @"canvas" : (self.accent ? @"primary-soft" : @"surface")) setFill];
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, .5, .5) xRadius:8 yRadius:8]; [shape fill];
    if (!self.canvas) { [ReminderColor(self.accent ? @"primary" : @"hairline") setStroke]; shape.lineWidth = 1; [shape stroke]; }
}
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self setNeedsDisplay:YES]; }
@end
@interface ReminderClock : NSView
@end
@implementation ReminderClock
- (void)drawRect:(NSRect)dirtyRect { DrawReminderClock(self.bounds); }
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self setNeedsDisplay:YES]; }
@end

@interface PomodoroIllustration : NSView
@property BOOL resting;
@end
@implementation PomodoroIllustration
- (void)drawRect:(NSRect)dirtyRect {
    CGFloat size = MIN(self.bounds.size.width, self.bounds.size.height);
    CGFloat x = NSMidX(self.bounds) - size / 2, y = NSMidY(self.bounds) - size / 2;
    [ReminderColor(@"primary-soft") setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x, y, size, size)] fill];
    NSRect face = NSMakeRect(x + size * .18, y + size * .18, size * .64, size * .64);
    [ReminderColor(@"canvas") setFill];
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:face]; [circle fill];
    [ReminderColor(@"primary") setStroke]; circle.lineWidth = size * .035; [circle stroke];
    if (self.resting) {
        NSBezierPath *eyes = [NSBezierPath bezierPath]; eyes.lineWidth = size * .035; eyes.lineCapStyle = NSLineCapStyleRound;
        [eyes moveToPoint:NSMakePoint(x + size * .35, y + size * .50)]; [eyes lineToPoint:NSMakePoint(x + size * .44, y + size * .46)];
        [eyes moveToPoint:NSMakePoint(x + size * .56, y + size * .46)]; [eyes lineToPoint:NSMakePoint(x + size * .65, y + size * .50)]; [eyes stroke];
        [ReminderColor(@"ink-mute") setFill];
        NSDictionary *attributes = @{NSFontAttributeName: [NSFont boldSystemFontOfSize:size * .20], NSForegroundColorAttributeName: ReminderColor(@"ink-mute")};
        [@"z" drawAtPoint:NSMakePoint(x + size * .67, y + size * .66) withAttributes:attributes];
    } else {
        [ReminderColor(@"ink") setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x + size * .34, y + size * .48, size * .07, size * .07)] fill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x + size * .59, y + size * .48, size * .07, size * .07)] fill];
        NSBezierPath *smile = [NSBezierPath bezierPath]; smile.lineWidth = size * .035; smile.lineCapStyle = NSLineCapStyleRound;
        [smile moveToPoint:NSMakePoint(x + size * .41, y + size * .36)];
        [smile curveToPoint:NSMakePoint(x + size * .59, y + size * .36) controlPoint1:NSMakePoint(x + size * .45, y + size * .29) controlPoint2:NSMakePoint(x + size * .55, y + size * .29)]; [smile stroke];
        [ReminderColor(@"primary") setStroke];
        for (NSNumber *angle in @[@0, @90, @180, @270]) {
            CGFloat radians = angle.doubleValue * M_PI / 180.0;
            NSPoint start = NSMakePoint(x + size * .5 + cos(radians) * size * .39, y + size * .5 + sin(radians) * size * .39);
            NSPoint end = NSMakePoint(x + size * .5 + cos(radians) * size * .47, y + size * .5 + sin(radians) * size * .47);
            NSBezierPath *ray = [NSBezierPath bezierPath]; ray.lineWidth = size * .03; [ray moveToPoint:start]; [ray lineToPoint:end]; [ray stroke];
        }
    }
}
- (void)viewDidChangeEffectiveAppearance { [super viewDidChangeEffectiveAppearance]; [self setNeedsDisplay:YES]; }
@end

static NSString *TemporaryJSONFile(NSDictionary *settings, NSString *prefix) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:settings options:0 error:nil];
    NSString *temporary = [NSTemporaryDirectory() stringByAppendingPathComponent:[prefix stringByAppendingString:NSUUID.UUID.UUIDString]];
    int descriptor = open(temporary.fileSystemRepresentation, O_WRONLY|O_CREAT|O_EXCL, 0600);
    if (descriptor < 0) return nil;
    const uint8_t *bytes = data.bytes; NSUInteger written = 0;
    while (written < data.length) { ssize_t count = write(descriptor, bytes + written, data.length - written); if (count <= 0) break; written += (NSUInteger)count; }
    close(descriptor);
    if (written != data.length) { unlink(temporary.fileSystemRepresentation); return nil; }
    return temporary;
}

static NSString *const MeetingCenterPreference = @"meetingNotificationCentered";
static NSString *const MeetingPanelInputPrefix = @"tokitomo-meeting-";

static BOOL SendMeetingNotification(UNNotificationRequest *request, BOOL centered) {
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block BOOL accepted = NO;
    NSString *input = nil;
    if (centered) {
        input = TemporaryJSONFile(@{@"title": request.content.title, @"subject": request.content.body}, MeetingPanelInputPrefix);
        if (!input) return NO;
        NSURL *helper = [NSBundle.mainBundle.resourceURL URLByAppendingPathComponent:@"reminders/MTGのお知らせ.app" isDirectory:YES];
        NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration];
        configuration.createsNewApplicationInstance = YES;
        configuration.promptsUserIfNeeded = NO;
        configuration.addsToRecentItems = NO;
        configuration.arguments = @[input.lastPathComponent];
        [NSWorkspace.sharedWorkspace openApplicationAtURL:helper configuration:configuration completionHandler:^(NSRunningApplication *app, NSError *error) {
            accepted = app != nil && error == nil;
            dispatch_semaphore_signal(done);
        }];
    } else {
        [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request withCompletionHandler:^(NSError *error) {
            accepted = error == nil;
            dispatch_semaphore_signal(done);
        }];
    }
    BOOL sent = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0 && accepted;
    if (!sent && input) unlink(input.fileSystemRepresentation);
    return sent;
}

static NSDictionary *ReadMeetingPanelInput(NSString *name) {
    if (![name hasPrefix:MeetingPanelInputPrefix] ||
        ![[NSUUID alloc] initWithUUIDString:[name substringFromIndex:MeetingPanelInputPrefix.length]]) return nil;
    NSString *file = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    NSData *data = [NSData dataWithContentsOfFile:file];
    if (!data || unlink(file.fileSystemRepresentation) != 0) return nil;
    NSDictionary *input = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![input isKindOfClass:NSDictionary.class] || ![input[@"title"] isKindOfClass:NSString.class] ||
        ![input[@"subject"] isKindOfClass:NSString.class]) return nil;
    return input;
}

@interface ReminderController : NSObject <NSApplicationDelegate, UNUserNotificationCenterDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate>
@property NSWindow *window;
@property NSWindow *settingsWindow;
@property NSTextField *pomodoroSettingsSummary;
@property NSTextField *statusLabel;
@property NSTextField *statusBadge;
@property NSTextField *meetingStatus;
@property NSString *outlookEmail;
@property NSStackView *settingsLayout;
@property NSButton *meetingButton;
@property NSPopUpButton *meetingPlacement;
@property BOOL meetingsEnabled;
@property BOOL requestingMeetingAccess;
@property NSTextField *nextReminderTitle;
@property NSTextField *nextReminderDate;
@property NSTextField *nextReminderDetail;
@property NSStackView *managerLayout;
@property NSTimer *overviewTimer;
@property BOOL commandBusy;
@property BOOL overviewRefreshing;
@property BOOL overviewPendingRefresh;
@property NSUInteger overviewRevision;
@property NSButton *toggleButton;
@property NSMutableArray<NSButton *> *buttons;
@property BOOL notificationMode;
@property NSString *kind;
@property NSTimer *reminderTimer;
@property BOOL repeated;
@property BOOL showingAlert;
@property BOOL testMode;
@property BOOL launching;
@property NSMutableArray<NSString *> *pendingKinds;
@property (weak) ReminderController *owner;
@property NSMutableDictionary<NSString *, ReminderController *> *notifications;
@property NSTimer *enabledTimer;
@property NSTextField *reminderLabel;
@property NSPopUpButton *snoozeChoice;
@property NSWindow *recorderWindow;
@property WKWebView *recorderWebView;
@property NSTextField *recorderStatus;
@property NSWindow *scheduleWindow;
@property NSButton *scheduleSaveButton;
@property NSArray<NSButton *> *weekdayButtons;
@property NSArray<NSDatePicker *> *startPickers;
@property NSArray<NSDatePicker *> *endPickers;
@property NSDatePicker *commonStartPicker;
@property NSDatePicker *commonEndPicker;
@property NSButton *applyCommonScheduleButton;
@property BOOL scheduleBusy;
@property NSStackView *scheduleLayout;
@property NSView *weeklySettingsCard;
@property NSTextField *scheduleHint;
@property NSStackView *notificationLayout;
@property NSStackView *notificationRecorderPanel;
@property NSButton *notificationRecorderButton;
@property NSLayoutConstraint *notificationFillConstraint;
@property BOOL notificationRecorderOpen;
@property BOOL recorderShowsBothPunches;
@property NSButton *showBothPunchesButton;
@property NSTextField *pomodoroTitleLabel;
@property NSTextField *pomodoroModeLabel;
@property NSTextField *pomodoroTimerLabel;
@property NSTextField *pomodoroDetailLabel;
@property PomodoroIllustration *pomodoroIllustration;
@property NSButton *pomodoroPrimaryButton;
@property NSButton *pomodoroStopButton;
@property NSButton *pomodoroSettingsButton;
@property NSTimer *pomodoroTimer;
@property BOOL pomodoroRunning;
@property BOOL pomodoroPaused;
@property BOOL pomodoroResting;
@property BOOL pomodoroAwaitingConfirmation;
@property NSAlert *pomodoroTransitionAlert;
@property NSInteger pomodoroRemainingSeconds;
- (NSString *)blockedPunchLabel;
@end

@implementation ReminderController
- (NSString *)resources { return [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents/Resources"]; }
- (NSUserDefaults *)meetingPreferences { return NSUserDefaults.standardUserDefaults; }
- (BOOL)centerMeetingNotifications { return [[self meetingPreferences] boolForKey:MeetingCenterPreference]; }
- (void)setBusy:(BOOL)busy {
    self.commandBusy = busy;
    if (busy) self.overviewRevision++;
    for (NSButton *button in self.buttons) button.enabled = !busy;
    self.meetingButton.enabled = !busy && !self.requestingMeetingAccess;
    self.meetingPlacement.enabled = !busy && !self.requestingMeetingAccess;
    self.pomodoroPrimaryButton.enabled = !busy && !self.pomodoroAwaitingConfirmation;
    self.pomodoroStopButton.enabled = !busy && self.pomodoroRunning;
}
- (void)runCommand:(NSString *)command input:(NSString *)input completion:(void (^)(BOOL, NSString *))completion {
    [self runCommand:command input:input blocking:YES completion:completion];
}
- (void)runCommand:(NSString *)command input:(NSString *)input blocking:(BOOL)blocking completion:(void (^)(BOOL, NSString *))completion {
    if (blocking) [self setBusy:YES];
    NSString *runner = [[self resources] stringByAppendingPathComponent:@"launch-manager.sh"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            NSTask *task = [[NSTask alloc] init];
            task.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
            task.arguments = input ? @[runner, command, input] : @[runner, command];
            NSPipe *pipe = [NSPipe pipe], *errors = [NSPipe pipe]; task.standardOutput = pipe; task.standardError = errors;
            NSError *error = nil;
            BOOL launched = [task launchAndReturnError:&error];
            __block NSData *errorData = nil;
            dispatch_group_t reads = dispatch_group_create();
            if (launched) dispatch_group_async(reads, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ errorData = [errors.fileHandleForReading readDataToEndOfFile]; });
            NSData *data = launched ? [pipe.fileHandleForReading readDataToEndOfFile] : nil;
            if (launched) { [task waitUntilExit]; dispatch_group_wait(reads, DISPATCH_TIME_FOREVER); }
            BOOL ok = launched && task.terminationStatus == 0;
            NSData *messageData = !ok && errorData.length ? errorData : data;
            NSString *message = messageData ? [[NSString alloc] initWithData:messageData encoding:NSUTF8StringEncoding] : @"アプリの操作を実行できませんでした。";
            message = [message stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            dispatch_async(dispatch_get_main_queue(), ^{ if (blocking) [self setBusy:NO]; completion(ok, message ?: @"もう一度お試しください。"); });
        }
    });
}
- (void)showMessage:(NSString *)message {
    NSAlert *alert = [[NSAlert alloc] init]; alert.messageText = @"ときとも";
    alert.icon = [self clockImage];
    alert.informativeText = message; [alert addButtonWithTitle:@"閉じる"];
    NSWindow *parent = self.scheduleWindow.visible ? self.scheduleWindow : (self.settingsWindow.visible ? self.settingsWindow : self.window);
    [alert beginSheetModalForWindow:parent completionHandler:nil];
}
- (NSString *)overviewDate:(NSString *)value format:(NSString *)format {
    if (![value isKindOfClass:NSString.class]) return @"";
    NSISO8601DateFormatter *iso = [[NSISO8601DateFormatter alloc] init];
    iso.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
    NSDate *date = [iso dateFromString:value];
    if (!date) return @"";
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init]; formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"ja_JP"];
    formatter.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Tokyo"]; formatter.dateFormat = format;
    return [formatter stringFromDate:date];
}
- (void)updateManagerLayout {
    if (!self.managerLayout) return;
    [self.window.contentView layoutSubtreeIfNeeded];
    [self.window setContentSize:NSMakeSize(560, ceil(self.managerLayout.fittingSize.height + 48))];
}
- (void)applyOverview:(NSDictionary *)view {
    BOOL configured = [view[@"configured"] boolValue], enabled = [view[@"enabled"] boolValue];
    self.toggleButton.title = enabled ? @"通知を停止" : @"通知を再開";
    self.statusBadge.stringValue = configured ? @"● 週間予定を設定済み" : @"○ 予定はまだ未設定です";
    self.statusLabel.stringValue = configured ? @"出勤は予定の5分前、退勤は予定時刻に通知します。" : @"曜日と出勤・退勤時刻を設定してください。";
    NSDictionary *next = [view[@"nextReminder"] isKindOfClass:NSDictionary.class] ? view[@"nextReminder"] : nil;
    self.outlookEmail = view[@"outlookEmail"] ?: @"";
    self.meetingsEnabled = [view[@"meetingsEnabled"] boolValue];
    self.meetingButton.title = self.meetingsEnabled ? @"通知を停止" : @"通知を開始";
    NSString *status = @"OutlookのMTGを開始5分前に通知します。";
    if (self.meetingsEnabled) {
        status = self.outlookEmail.length
            ? @"開始5分前に通知します。出席者欄がない予定は、Teamsの参加リンクや登録した件名で判定します。"
            : @"Macに同期したExchange予定表を使います。通知は開始5分前です。";
        status = [status stringByAppendingString:@"\nスリープから復帰すると、終了前の未通知のMTGもお知らせします。"];
    }
    self.meetingStatus.stringValue = view[@"meetingStatus"] ?: status;
    NSDictionary *meeting = view[@"nextMeeting"];
    if (meeting && (!next || [meeting[@"dueAt"] compare:next[@"dueAt"]] == NSOrderedAscending)) next = meeting;
    self.nextReminderDate.hidden = !next; self.nextReminderDetail.hidden = !next;
    if (next) {
        NSString *start = [self overviewDate:next[@"plannedAt"] format:@"H:mm"];
        self.nextReminderDate.stringValue = [self overviewDate:next[@"dueAt"] format:@"M月d日（EEE）H:mm"];
        if ([next[@"kind"] isEqualToString:@"meeting"]) {
            self.nextReminderTitle.stringValue = @"次はMTGのお知らせ";
            self.nextReminderDetail.stringValue = [NSString stringWithFormat:@"%@開始　%@", start, next[@"subject"]];
        } else {
            BOOL arrival = [next[@"kind"] isEqualToString:@"start"];
            self.nextReminderTitle.stringValue = arrival ? @"次は出勤のお知らせ" : @"次は退勤のお知らせ";
            self.nextReminderDetail.stringValue = [NSString stringWithFormat:@"%@予定 %@%@", arrival ? @"出勤" : @"退勤", start, arrival ? @" の5分前" : @" になったら"];
        }
    } else if (self.meetingsEnabled) {
        self.nextReminderTitle.stringValue = view[@"meetingIssue"] ?: @"向こう8日間に通知予定はありません";
    } else {
        self.nextReminderTitle.stringValue = !configured ? @"次のお知らせは、設定後に表示します" : !enabled ? @"お知らせはお休み中です" : @"向こう8日間に出勤・退勤の予定はありません";
        self.nextReminderDetail.hidden = configured && enabled;
        self.nextReminderDetail.stringValue = !configured ? @"右上の設定から、曜日・出退勤時刻を設定してください。" : !enabled ? @"右上の設定で「通知を再開」できます。" : @"";
    }
    if (self.settingsLayout) {
        [self.settingsWindow.contentView layoutSubtreeIfNeeded];
        [self.settingsWindow setContentSize:NSMakeSize(560, ceil(self.settingsLayout.fittingSize.height + 48))];
    }
    if (configured && !enabled) self.statusLabel.stringValue = @"打刻通知は停止中です。「通知を再開」から再開できます。";
    [self updateManagerLayout];
}
- (void)loadMeetingOverview:(NSDictionary *)view completion:(void (^)(NSDictionary *))completion {
    if (![view[@"meetingsEnabled"] boolValue]) { completion(view); return; }
    BOOL centered = [self centerMeetingNotifications];
    void (^load)(UNNotificationSettings *) = ^(UNNotificationSettings *settings) {
        NSMutableDictionary *result = [view mutableCopy];
        NSString *issue = nil;
        BOOL useLink = [view[@"outlookEmail"] length] > 0;
        if (!useLink && !MeetingCalendarAllowed()) issue = @"システム設定でカレンダーへのアクセスを許可してください。";
        else if (!centered && settings.authorizationStatus != UNAuthorizationStatusAuthorized && settings.authorizationStatus != UNAuthorizationStatusProvisional)
            issue = @"システム設定で「ときとも」の通知を許可してください。";
        if (issue) {
            result[@"meetingIssue"] = @"MTGの通知には許可が必要です";
            result[@"meetingStatus"] = issue;
        } else {
            NSDictionary *history = [NSUserDefaults.standardUserDefaults dictionaryForKey:MeetingHistory] ?: @{};
            NSArray *targets = useLink ? OutlookLinkMeetings(8 * 86400, history, &issue) : MeetingsInWindow([EKEventStore new], NSDate.date, 8 * 86400, history);
            NSPredicate *future = [NSPredicate predicateWithFormat:@"start > %@", NSDate.date];
            NSDictionary *meeting = [targets filteredArrayUsingPredicate:future].firstObject;
            if (meeting) {
                NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
                iso.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
                result[@"nextMeeting"] = @{@"kind": @"meeting", @"subject": meeting[@"subject"],
                    @"plannedAt": [iso stringFromDate:meeting[@"start"]], @"dueAt": [iso stringFromDate:meeting[@"due"]]};
            }
            if (issue) {
                result[@"meetingStatus"] = issue;
                result[@"meetingIssue"] = @"MTGの取得状況を設定で確認してください";
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
    };
    if (centered) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ load(nil); });
    else [UNUserNotificationCenter.currentNotificationCenter getNotificationSettingsWithCompletionHandler:load];
}
- (void)refreshOverview:(BOOL)force {
    if (self.commandBusy || self.overviewRefreshing) { if (force) self.overviewPendingRefresh = YES; return; }
    self.overviewRefreshing = YES;
    NSUInteger revision = self.overviewRevision;
    if (force) self.statusLabel.stringValue = @"予定を確認しています…";
    [self runCommand:force ? @"overview-refresh" : @"overview" input:nil blocking:NO completion:^(BOOL ok, NSString *text) {
        NSDictionary *parsed = ok ? [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
        [self loadMeetingOverview:[parsed isKindOfClass:NSDictionary.class] ? parsed : nil completion:^(NSDictionary *view) {
            self.overviewRefreshing = NO;
            if (revision == self.overviewRevision) {
                if (view) [self applyOverview:view];
                else {
                    self.statusBadge.stringValue = @"△ 予定を確認できませんでした";
                    self.statusLabel.stringValue = @"しばらくしてから、もう一度お試しください。";
                    self.nextReminderTitle.stringValue = @"次のお知らせを確認できませんでした";
                    self.nextReminderDate.hidden = YES; self.nextReminderDetail.hidden = YES; [self updateManagerLayout];
                }
            }
            if (self.overviewPendingRefresh && !self.commandBusy) { self.overviewPendingRefresh = NO; [self refreshOverview:YES]; }
        }];
    }];
}
- (void)refreshStatus { [self refreshOverview:YES]; }
- (void)refreshOverviewTimer:(NSTimer *)timer {
    if ((self.window.visible || self.settingsWindow.visible) && !self.window.attachedSheet && !self.settingsWindow.attachedSheet && !self.scheduleWindow.visible) [self refreshOverview:NO];
}
- (NSButton *)button:(NSString *)title selector:(SEL)selector {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:selector];
    button.bezelStyle = NSBezelStyleRounded; button.translatesAutoresizingMaskIntoConstraints = NO;
    button.font = [NSFont systemFontOfSize:14];
    [button.heightAnchor constraintEqualToConstant:34].active = YES;
    [self.buttons addObject:button]; return button;
}
- (NSImage *)clockImage {
    return [NSImage imageWithSize:NSMakeSize(128, 128) flipped:NO drawingHandler:^BOOL(NSRect rect) { DrawReminderClock(rect); return YES; }];
}
- (NSTextField *)label:(NSString *)text size:(CGFloat)size strong:(BOOL)strong muted:(BOOL)muted {
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.font = [NSFont systemFontOfSize:size weight:strong ? NSFontWeightSemibold : NSFontWeightRegular];
    label.textColor = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        __block NSColor *color; [appearance performAsCurrentDrawingAppearance:^{ color = ReminderColor(muted ? @"ink-mute" : @"ink"); }]; return color;
    }];
    return label;
}
- (NSStackView *)verticalStack:(CGFloat)spacing {
    NSStackView *stack = [[NSStackView alloc] init]; stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading; stack.spacing = spacing; stack.translatesAutoresizingMaskIntoConstraints = NO;
    return stack;
}
- (NSView *)card:(NSView *)content {
    ReminderCard *card = [[ReminderCard alloc] init]; card.translatesAutoresizingMaskIntoConstraints = NO;
    content.translatesAutoresizingMaskIntoConstraints = NO; [card addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [content.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [content.topAnchor constraintEqualToAnchor:card.topAnchor constant:16],
        [content.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16]
    ]];
    return card;
}
- (NSView *)summaryCardWithIcon:(NSView *)icon content:(NSStackView *)content actions:(NSView *)actions {
    // All summary cards share the same icon column and text inset, including future cards.
    CGFloat iconSize = 56, gap = 12;
    NSView *row = [[NSView alloc] init];
    icon.identifier = @"summaryIcon"; content.identifier = @"summaryText";
    for (NSView *view in @[icon, content]) { view.translatesAutoresizingMaskIntoConstraints = NO; [row addSubview:view]; }
    [NSLayoutConstraint activateConstraints:@[
        [icon.widthAnchor constraintEqualToConstant:iconSize], [icon.heightAnchor constraintEqualToConstant:iconSize],
        [icon.leadingAnchor constraintEqualToAnchor:row.leadingAnchor], [icon.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [content.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:gap],
        [content.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [content.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor],
        [row.heightAnchor constraintGreaterThanOrEqualToAnchor:icon.heightAnchor]
    ]];
    NSLayoutConstraint *textHeight = [row.heightAnchor constraintEqualToAnchor:content.heightAnchor]; textHeight.priority = NSLayoutPriorityDefaultHigh; textHeight.active = YES;
    if (actions) {
        actions.translatesAutoresizingMaskIntoConstraints = NO; [row addSubview:actions];
        [NSLayoutConstraint activateConstraints:@[
            [actions.leadingAnchor constraintEqualToAnchor:content.trailingAnchor constant:gap],
            [actions.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
            [actions.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
            [row.heightAnchor constraintGreaterThanOrEqualToAnchor:actions.heightAnchor]
        ]];
    } else [content.trailingAnchor constraintEqualToAnchor:row.trailingAnchor].active = YES;
    for (NSView *label in content.arrangedSubviews) [label.widthAnchor constraintEqualToAnchor:content.widthAnchor].active = YES;
    NSView *card = [self card:row]; card.identifier = @"summaryCard"; return card;
}
- (void)addSettingsToTitlebar {
    NSImage *image = [NSImage imageWithSystemSymbolName:@"gearshape" accessibilityDescription:@"設定"];
    image = [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:16 weight:NSFontWeightRegular]];
    NSButton *settings = [NSButton buttonWithImage:image target:self action:@selector(openSettings:)];
    settings.translatesAutoresizingMaskIntoConstraints = NO; settings.bezelStyle = NSBezelStyleTexturedRounded; settings.showsBorderOnlyWhileMouseInside = YES;
    settings.toolTip = @"設定"; settings.accessibilityLabel = @"設定"; [self.buttons addObject:settings];
    NSTitlebarAccessoryViewController *accessory = [[NSTitlebarAccessoryViewController alloc] init]; accessory.layoutAttribute = NSLayoutAttributeRight;
    accessory.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 44, 28)]; [accessory.view addSubview:settings];
    [NSLayoutConstraint activateConstraints:@[
        [settings.widthAnchor constraintEqualToConstant:32], [settings.heightAnchor constraintEqualToConstant:28],
        [settings.centerYAnchor constraintEqualToAnchor:accessory.view.centerYAnchor],
        [settings.trailingAnchor constraintEqualToAnchor:accessory.view.trailingAnchor constant:-8]
    ]];
    [self.window addTitlebarAccessoryViewController:accessory];
}
- (NSUserDefaults *)pomodoroPreferences { return [[NSUserDefaults alloc] initWithSuiteName:@"com.outlook-attendance-reminder.pomodoro"]; }
- (NSInteger)pomodoroMinutesForKey:(NSString *)key fallback:(NSInteger)fallback {
    NSInteger value = [[self pomodoroPreferences] integerForKey:key];
    return value >= 1 && value <= 120 ? value : fallback;
}
- (NSInteger)pomodoroFocusMinutes { return [self pomodoroMinutesForKey:@"focusMinutes" fallback:25]; }
- (NSInteger)pomodoroBreakMinutes { return [self pomodoroMinutesForKey:@"breakMinutes" fallback:5]; }
- (NSInteger)pomodoroCurrentDurationSeconds { return (self.pomodoroResting ? [self pomodoroBreakMinutes] : [self pomodoroFocusMinutes]) * 60; }
- (NSImage *)pomodoroImageForResting:(BOOL)resting {
    return [NSImage imageWithSize:NSMakeSize(128, 128) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        PomodoroIllustration *illustration = [[PomodoroIllustration alloc] initWithFrame:rect]; illustration.resting = resting; [illustration drawRect:rect]; return YES;
    }];
}
- (void)updatePomodoroUI {
    if (!self.pomodoroModeLabel) return;
    NSInteger seconds = MAX(0, self.pomodoroRemainingSeconds);
    NSInteger minutes = seconds / 60, remainder = seconds % 60;
    NSString *mode = self.pomodoroResting ? @"休憩モード" : @"集中モード";
    self.pomodoroModeLabel.hidden = !self.pomodoroRunning;
    NSString *state = self.pomodoroAwaitingConfirmation ? @"・開始待ち" : self.pomodoroPaused ? @"・一時停止中" : @"";
    self.pomodoroModeLabel.stringValue = self.pomodoroRunning ? [mode stringByAppendingString:state] : @"";
    self.pomodoroTimerLabel.stringValue = [NSString stringWithFormat:@"%02ld:%02ld", (long)minutes, (long)remainder];
    self.pomodoroDetailLabel.stringValue = [NSString stringWithFormat:@"集中 %ld分・休憩 %ld分", (long)[self pomodoroFocusMinutes], (long)[self pomodoroBreakMinutes]];
    self.pomodoroSettingsSummary.stringValue = self.pomodoroDetailLabel.stringValue;
    self.pomodoroIllustration.resting = self.pomodoroResting; [self.pomodoroIllustration setNeedsDisplay:YES];
    self.pomodoroPrimaryButton.title = self.pomodoroRunning ? (self.pomodoroPaused ? @"再開" : @"一時停止") : @"開始";
    self.pomodoroPrimaryButton.enabled = !self.commandBusy && !self.pomodoroAwaitingConfirmation;
    self.pomodoroStopButton.hidden = !self.pomodoroRunning;
    self.pomodoroStopButton.enabled = self.pomodoroRunning && !self.commandBusy;
    self.pomodoroPrimaryButton.toolTip = self.pomodoroRunning ? (self.pomodoroPaused ? @"残り時間から再開します" : @"集中・休憩タイマーを一時停止します") : @"集中と休憩を交互に始めます";
    [self updateManagerLayout];
}
- (void)showPomodoroTransition {
    NSAlert *alert = [[NSAlert alloc] init]; BOOL resting = self.pomodoroResting;
    alert.messageText = resting ? @"休憩をはじめましょう" : @"集中モードをはじめます";
    alert.informativeText = [NSString stringWithFormat:@"「続ける」を押すと、%ld分の%@タイマーを開始します。", (long)(resting ? [self pomodoroBreakMinutes] : [self pomodoroFocusMinutes]), resting ? @"休憩" : @"集中"];
    alert.icon = [self pomodoroImageForResting:resting]; [alert addButtonWithTitle:@"続ける"];
    self.pomodoroTransitionAlert = alert;
    if (self.window) {
        [self.window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
        [alert beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
            if (self.pomodoroTransitionAlert != alert) return;
            self.pomodoroTransitionAlert = nil;
            if (response == NSAlertFirstButtonReturn) [self continuePomodoro]; else [self stopPomodoro:nil];
        }];
    }
}
- (void)startPomodoroTimer {
    [self.pomodoroTimer invalidate];
    self.pomodoroTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(pomodoroTick:) userInfo:nil repeats:YES];
}
- (void)startPomodoroMode:(BOOL)resting announce:(BOOL)announce {
    [self dismissPomodoroTransition];
    [self.pomodoroTimer invalidate]; self.pomodoroTimer = nil;
    self.pomodoroResting = resting; self.pomodoroRemainingSeconds = [self pomodoroCurrentDurationSeconds];
    self.pomodoroRunning = YES; self.pomodoroPaused = NO; self.pomodoroAwaitingConfirmation = announce;
    [self updatePomodoroUI];
    if (announce) [self showPomodoroTransition]; else [self startPomodoroTimer];
}
- (void)continuePomodoro {
    if (!self.pomodoroRunning || !self.pomodoroAwaitingConfirmation) return;
    self.pomodoroAwaitingConfirmation = NO; [self startPomodoroTimer]; [self updatePomodoroUI];
}
- (void)dismissPomodoroTransition {
    NSAlert *alert = self.pomodoroTransitionAlert; self.pomodoroTransitionAlert = nil;
    self.pomodoroAwaitingConfirmation = NO;
    if (alert.window.sheetParent) [alert.window.sheetParent endSheet:alert.window returnCode:NSModalResponseCancel];
}
- (void)startPomodoro:(id)sender { [self startPomodoroMode:NO announce:YES]; }
- (void)pauseOrResumePomodoro:(id)sender {
    if (!self.pomodoroRunning) { [self startPomodoro:nil]; return; }
    if (self.pomodoroAwaitingConfirmation) return;
    self.pomodoroPaused = !self.pomodoroPaused;
    if (self.pomodoroPaused) { [self.pomodoroTimer invalidate]; self.pomodoroTimer = nil; }
    else [self startPomodoroTimer];
    [self updatePomodoroUI];
}
- (void)stopPomodoro:(id)sender {
    [self dismissPomodoroTransition];
    [self.pomodoroTimer invalidate]; self.pomodoroTimer = nil;
    self.pomodoroRunning = NO; self.pomodoroPaused = NO; self.pomodoroResting = NO;
    self.pomodoroRemainingSeconds = [self pomodoroFocusMinutes] * 60; [self updatePomodoroUI];
}
- (void)pomodoroTick:(NSTimer *)timer {
    if (!self.pomodoroRunning || self.pomodoroPaused || self.pomodoroAwaitingConfirmation) return;
    self.pomodoroRemainingSeconds--;
    if (self.pomodoroRemainingSeconds <= 0) [self startPomodoroMode:!self.pomodoroResting announce:YES];
    else [self updatePomodoroUI];
}
- (void)configurePomodoro:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init]; alert.messageText = @"ポモドーロの設定"; alert.icon = [self pomodoroImageForResting:NO];
    alert.informativeText = @"集中と休憩の長さを分で設定できます。進行中の場合は、次のモードから反映します。";
    NSStackView *fields = [self verticalStack:8]; fields.frame = NSMakeRect(0, 0, 300, 68);
    NSTextField *focus = [NSTextField textFieldWithString:[NSString stringWithFormat:@"%ld", (long)[self pomodoroFocusMinutes]]];
    NSTextField *breakField = [NSTextField textFieldWithString:[NSString stringWithFormat:@"%ld", (long)[self pomodoroBreakMinutes]]];
    for (NSTextField *field in @[focus, breakField]) { field.alignment = NSTextAlignmentRight; field.formatter = [[NSNumberFormatter alloc] init]; [field.widthAnchor constraintEqualToConstant:56].active = YES; }
    NSStackView *focusRow = [NSStackView stackViewWithViews:@[[self label:@"集中" size:14 strong:YES muted:NO], focus, [self label:@"分" size:14 strong:NO muted:YES]]]; focusRow.spacing = 8;
    NSStackView *breakRow = [NSStackView stackViewWithViews:@[[self label:@"休憩" size:14 strong:YES muted:NO], breakField, [self label:@"分" size:14 strong:NO muted:YES]]]; breakRow.spacing = 8;
    [fields addArrangedSubview:focusRow]; [fields addArrangedSubview:breakRow]; alert.accessoryView = fields;
    [alert addButtonWithTitle:@"保存"]; [alert addButtonWithTitle:@"キャンセル"];
    void (^completion)(NSModalResponse) = ^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        NSInteger focusMinutes = focus.integerValue, breakMinutes = breakField.integerValue;
        if (focusMinutes < 1 || focusMinutes > 120 || breakMinutes < 1 || breakMinutes > 120) { [self showMessage:@"集中と休憩は、1〜120分で入力してください。"]; return; }
        NSUserDefaults *prefs = [self pomodoroPreferences]; [prefs setInteger:focusMinutes forKey:@"focusMinutes"]; [prefs setInteger:breakMinutes forKey:@"breakMinutes"];
        if (!self.pomodoroRunning) self.pomodoroRemainingSeconds = focusMinutes * 60;
        [self updatePomodoroUI];
    };
    NSWindow *parent = self.settingsWindow.visible ? self.settingsWindow : self.window;
    if (parent.visible) [alert beginSheetModalForWindow:parent completionHandler:completion]; else completion([alert runModal]);
}
- (void)toggleMeetings:(id)sender {
    if (self.commandBusy || self.requestingMeetingAccess) return;
    if (self.meetingsEnabled) {
        [self runCommand:@"stop-meetings" input:nil completion:^(BOOL ok, NSString *message) {
            if (!ok) [self showMessage:message];
            [self refreshStatus];
        }];
        return;
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Outlookの予定表を接続"; alert.icon = [self clockImage];
    alert.informativeText = @"Outlookの「予定表の公開」で取得したICSリンクと、自分のメールアドレスを入力してください。";
    NSSecureTextField *url = [NSSecureTextField new];
    url.placeholderString = self.outlookEmail.length ? @"登録済み（変更するときだけ入力）" : @"https://…/calendar.ics";
    url.accessibilityLabel = @"OutlookのICSリンク";
    NSTextField *email = [NSTextField new];
    email.stringValue = self.outlookEmail ?: @""; email.placeholderString = @"name@example.com";
    email.accessibilityLabel = @"自分のメールアドレス";
    NSStackView *fields = [self verticalStack:6];
    [fields addArrangedSubview:[self label:@"ICSリンク" size:13 strong:YES muted:NO]]; [fields addArrangedSubview:url];
    [fields addArrangedSubview:[self label:@"自分のメールアドレス" size:13 strong:YES muted:NO]]; [fields addArrangedSubview:email];
    for (NSView *field in @[url, email]) [field.widthAnchor constraintEqualToConstant:360].active = YES;
    fields.frame = NSMakeRect(0, 0, 360, fields.fittingSize.height);
    alert.accessoryView = fields;
    [alert addButtonWithTitle:@"ICSで接続"]; [alert addButtonWithTitle:@"キャンセル"]; [alert addButtonWithTitle:@"同期済みのExchangeを使う"];
    alert.window.initialFirstResponder = url;
    [alert beginSheetModalForWindow:self.settingsWindow completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn) [self authorizeMeetings:@{@"url": url.stringValue, @"email": email.stringValue}];
        else if (response == NSAlertThirdButtonReturn) [self authorizeMeetings:nil];
    }];
}
- (void)authorizeMeetings:(NSDictionary *)link {
    self.requestingMeetingAccess = YES;
    self.meetingButton.enabled = NO;
    self.meetingPlacement.enabled = NO;
    BOOL centered = [self centerMeetingNotifications];
    void (^finish)(NSString *) = ^(NSString *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.requestingMeetingAccess = NO;
            self.meetingButton.enabled = !self.commandBusy;
            self.meetingPlacement.enabled = !self.commandBusy;
            if (error) { [self showMessage:error]; return; }
            NSString *input = link ? TemporaryJSONFile(link, @"tokitomo-settings-") : nil;
            if (link && !input) { [self showMessage:@"Outlookの接続設定を保存できませんでした。"]; return; }
            [self runCommand:link ? @"connect-outlook" : @"start-meetings" input:input completion:^(BOOL ok, NSString *message) {
                if (input) unlink(input.fileSystemRepresentation);
                if (message.length) [self showMessage:message];
                [self refreshStatus];
            }];
        });
    };
    void (^requestNotifications)(void) = ^{
        if (centered) { finish(nil); return; }
        [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound completionHandler:^(BOOL allowed, NSError *error) {
            finish(allowed ? nil : @"システム設定の「通知」で「ときとも」の通知を許可してください。");
        }];
    };
    if (link) { requestNotifications(); return; }
    EKEventStore *store = [EKEventStore new];
    RequestMeetingCalendar(store, ^(BOOL granted, NSError *error) {
        if (!granted) { finish(@"システム設定で「ときとも」にカレンダーへのアクセスを許可してください。"); return; }
        for (EKCalendar *calendar in [store calendarsForEntityType:EKEntityTypeEvent]) {
            if (calendar.type == EKCalendarTypeExchange) { requestNotifications(); return; }
        }
        finish(@"Macの「インターネットアカウント」でExchangeのカレンダーを有効にしてください。");
    });
}
- (void)presentOutlookSubjectRules:(NSDictionary *)rules error:(NSString *)error {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"通知する件名を設定";
    alert.icon = [self clockImage];
    NSString *instructions = @"Outlookの公開予定表で参加者欄がない予定に適用します。件名を1行に1件ずつ入力してください。";
    alert.informativeText = error.length ? [instructions stringByAppendingFormat:@"\n\n%@", error] : instructions;
    NSStackView *fields = [self verticalStack:8];
    fields.frame = NSMakeRect(0, 0, 400, 218);
    NSMutableDictionary<NSString *, NSTextView *> *editors = [NSMutableDictionary dictionary];
    NSArray *modes = @[@"exact", @"contains"];
    NSArray *labels = @[@"全文一致", @"含む"];
    for (NSUInteger index = 0; index < modes.count; index++) {
        NSString *mode = modes[index], *label = labels[index];
        [fields addArrangedSubview:[self label:label size:13 strong:YES muted:NO]];
        NSScrollView *scroll = [NSTextView scrollableTextView];
        scroll.borderType = NSBezelBorder;
        NSTextView *editor = (NSTextView *)scroll.documentView;
        editor.richText = NO;
        editor.automaticQuoteSubstitutionEnabled = NO;
        editor.automaticDashSubstitutionEnabled = NO;
        editor.automaticTextReplacementEnabled = NO;
        editor.automaticSpellingCorrectionEnabled = NO;
        editor.font = [NSFont systemFontOfSize:14];
        editor.textContainerInset = NSMakeSize(4, 6);
        editor.accessibilityLabel = label;
        editor.string = rules[mode] ?: @"";
        editors[mode] = editor;
        [fields addArrangedSubview:scroll];
        [scroll.widthAnchor constraintEqualToConstant:400].active = YES;
        [scroll.heightAnchor constraintEqualToConstant:86].active = YES;
    }
    alert.accessoryView = fields;
    NSButton *save = [alert addButtonWithTitle:@"保存"];
    NSButton *cancel = [alert addButtonWithTitle:@"キャンセル"];
    editors[@"exact"].nextKeyView = editors[@"contains"];
    editors[@"contains"].nextKeyView = save;
    save.nextKeyView = cancel;
    cancel.nextKeyView = editors[@"exact"];
    alert.window.initialFirstResponder = editors[@"exact"];
    [alert beginSheetModalForWindow:self.settingsWindow completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        NSDictionary *values = @{@"exact": editors[@"exact"].string, @"contains": editors[@"contains"].string};
        NSString *input = TemporaryJSONFile(values, @"tokitomo-settings-");
        if (!input) {
            [self presentOutlookSubjectRules:values error:@"件名の設定を保存できませんでした。"];
            return;
        }
        [self runCommand:@"save-outlook-subject-rules" input:input completion:^(BOOL ok, NSString *message) {
            unlink(input.fileSystemRepresentation);
            if (ok) [self refreshStatus];
            else [self presentOutlookSubjectRules:values error:message];
        }];
    }];
}
- (void)configureOutlookSubjects:(id)sender {
    [self runCommand:@"outlook-subject-rules" input:nil completion:^(BOOL ok, NSString *message) {
        if (!ok) { [self showMessage:message]; return; }
        NSDictionary *saved = [NSJSONSerialization JSONObjectWithData:[message dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if (![saved isKindOfClass:NSDictionary.class]) { [self showMessage:@"件名の設定を読み取れませんでした。"]; return; }
        NSMutableDictionary *rules = [NSMutableDictionary dictionary];
        for (NSString *mode in @[@"exact", @"contains"]) {
            if ([saved[mode] isKindOfClass:NSArray.class]) rules[mode] = [saved[mode] componentsJoinedByString:@"\n"];
        }
        [self presentOutlookSubjectRules:rules error:nil];
    }];
}
- (void)changeMeetingPlacement:(NSPopUpButton *)sender {
    BOOL centered = sender.indexOfSelectedItem == 1;
    [[self meetingPreferences] setBool:centered forKey:MeetingCenterPreference];
    self.overviewRevision++;
    [self refreshStatus];
    if (!centered && self.meetingsEnabled) {
        [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound completionHandler:^(BOOL allowed, NSError *error) {
            if (allowed) dispatch_async(dispatch_get_main_queue(), ^{ [self refreshStatus]; });
        }];
    }
}
- (void)testMeetingNotification:(id)sender {
    BOOL centered = [self centerMeetingNotifications];
    void (^sendPreview)(void) = ^{
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UNMutableNotificationContent *content = [UNMutableNotificationContent new];
            content.title = @"MTGの表示テスト · 14:30開始";
            content.body = @"サンプル会議";
            content.sound = UNNotificationSound.defaultSound;
            UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString content:content trigger:nil];
            if (!SendMeetingNotification(request, centered)) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self showMessage:@"MTGの通知を表示できませんでした。"]; });
            }
        });
    };
    if (centered) { sendPreview(); return; }
    [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound completionHandler:^(BOOL allowed, NSError *error) {
        if (allowed) sendPreview();
        else dispatch_async(dispatch_get_main_queue(), ^{ [self showMessage:@"システム設定の「通知」で「ときとも」の通知を許可してください。"]; });
    }];
}
- (void)userNotificationCenter:(UNUserNotificationCenter *)center willPresentNotification:(UNNotification *)notification withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completion {
    completion(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList | UNNotificationPresentationOptionSound);
}
- (void)openSettings:(id)sender {
    if (!self.settingsWindow) {
        self.settingsWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,560,360) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        self.settingsWindow.title = @"設定"; self.settingsWindow.releasedWhenClosed = NO;
        ReminderCard *background = [[ReminderCard alloc] init]; background.canvas = YES; self.settingsWindow.contentView = background;
        NSStackView *stack = [self verticalStack:16]; self.settingsLayout = stack; [background addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:background.leadingAnchor constant:24],
            [stack.trailingAnchor constraintEqualToAnchor:background.trailingAnchor constant:-24],
            [stack.topAnchor constraintEqualToAnchor:background.topAnchor constant:24],
            [stack.bottomAnchor constraintLessThanOrEqualToAnchor:background.bottomAnchor constant:-24]
        ]];
        NSStackView *attendance = [self verticalStack:12];
        [attendance addArrangedSubview:[self label:@"打刻のお知らせ" size:18 strong:YES muted:NO]];
        [attendance addArrangedSubview:self.statusBadge]; [attendance addArrangedSubview:self.statusLabel];
        NSButton *configure = [self button:@"通知の予定を設定" selector:@selector(configureSchedule:)]; configure.toolTip = @"曜日ごとの出勤・退勤時刻を設定します";
        NSButton *test = [self button:@"表示をテスト" selector:@selector(testReminder:)]; test.toolTip = @"通知画面を確認します。再通知は予約しません";
        NSStackView *actions = [NSStackView stackViewWithViews:@[configure, self.toggleButton, test]]; actions.spacing = 12; actions.alignment = NSLayoutAttributeCenterY;
        [attendance addArrangedSubview:actions];
        NSView *attendanceCard = [self card:attendance]; [stack addArrangedSubview:attendanceCard]; [attendanceCard.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        [self.statusLabel.widthAnchor constraintEqualToAnchor:attendance.widthAnchor].active = YES;
        NSStackView *meetings = [self verticalStack:12];
        [meetings addArrangedSubview:[self label:@"MTGのお知らせ" size:18 strong:YES muted:NO]];
        self.meetingStatus = [self label:@"OutlookのMTGを開始5分前に通知します。" size:14 strong:NO muted:YES];
        [meetings addArrangedSubview:self.meetingStatus];
        [self.meetingStatus.widthAnchor constraintEqualToAnchor:meetings.widthAnchor].active = YES;
        self.meetingButton = [self button:self.meetingsEnabled ? @"通知を停止" : @"通知を開始" selector:@selector(toggleMeetings:)];
        self.meetingButton.toolTip = @"Outlook予定表のMTG通知を切り替えます";
        self.meetingPlacement = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        self.meetingPlacement.accessibilityLabel = @"MTGの表示位置";
        self.meetingPlacement.toolTip = @"MTGを右上に通知するか、確認するまで画面中央に表示するかを選びます";
        [self.meetingPlacement addItemsWithTitles:@[@"右上（バナー）", @"画面中央（確認まで表示）"]];
        [self.meetingPlacement selectItemAtIndex:[self centerMeetingNotifications] ? 1 : 0];
        self.meetingPlacement.target = self;
        self.meetingPlacement.action = @selector(changeMeetingPlacement:);
        NSStackView *placement = [NSStackView stackViewWithViews:@[[self label:@"表示位置" size:14 strong:YES muted:NO], self.meetingPlacement]];
        placement.spacing = 8;
        placement.alignment = NSLayoutAttributeCenterY;
        [meetings addArrangedSubview:placement];
        NSButton *meetingTest = [self button:@"表示をテスト" selector:@selector(testMeetingNotification:)];
        meetingTest.toolTip = @"選んだ位置にサンプルのMTG通知を表示します";
        NSButton *subjectRules = [self button:@"通知する件名を設定" selector:@selector(configureOutlookSubjects:)];
        subjectRules.toolTip = @"公開予定表に参加者欄がないとき、件名で通知する予定を指定します";
        NSStackView *meetingActions = [NSStackView stackViewWithViews:@[self.meetingButton, meetingTest, subjectRules]];
        meetingActions.spacing = actions.spacing;
        meetingActions.alignment = actions.alignment;
        [meetings addArrangedSubview:meetingActions];
        NSView *meetingCard = [self card:meetings]; [stack addArrangedSubview:meetingCard]; [meetingCard.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        NSStackView *pomodoro = [self verticalStack:12];
        [pomodoro addArrangedSubview:[self label:@"ポモドーロ" size:18 strong:YES muted:NO]];
        self.pomodoroSettingsSummary = [self label:self.pomodoroDetailLabel.stringValue size:14 strong:NO muted:YES]; [pomodoro addArrangedSubview:self.pomodoroSettingsSummary];
        self.pomodoroSettingsButton = [self button:@"時間を設定" selector:@selector(configurePomodoro:)]; self.pomodoroSettingsButton.toolTip = @"集中と休憩の時間を変更します";
        [pomodoro addArrangedSubview:self.pomodoroSettingsButton];
        NSView *pomodoroCard = [self card:pomodoro]; [stack addArrangedSubview:pomodoroCard]; [pomodoroCard.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        [background layoutSubtreeIfNeeded];
        [self.settingsWindow setContentSize:NSMakeSize(560, ceil(stack.fittingSize.height + 48))]; [self.settingsWindow center];
    }
    [self.settingsWindow makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    [self refreshStatus];
}
- (void)showManager {
    self.buttons = [NSMutableArray array];
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,560,620) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"ときとも"; self.window.releasedWhenClosed = NO; [self.window center];
    ReminderCard *background = [[ReminderCard alloc] init]; background.canvas = YES; self.window.contentView = background;
    NSStackView *stack = [self verticalStack:16]; self.managerLayout = stack; stack.detachesHiddenViews = YES;
    [self.window.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:self.window.contentView.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:self.window.contentView.trailingAnchor constant:-24],
        [stack.topAnchor constraintEqualToAnchor:self.window.contentView.topAnchor constant:24],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:self.window.contentView.bottomAnchor constant:-24]
    ]];
    ReminderClock *clock = [[ReminderClock alloc] init]; clock.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[[clock.widthAnchor constraintEqualToConstant:72], [clock.heightAnchor constraintEqualToConstant:72]]];
    clock.accessibilityLabel = @"笑顔の時計"; clock.accessibilityRole = NSAccessibilityImageRole;
    NSStackView *greeting = [self verticalStack:8];
    [greeting addArrangedSubview:[self label:@"ときとも" size:18 strong:YES muted:NO]];
    [greeting addArrangedSubview:[self label:@"仕事の時間に、ちょうどいいひと区切り。" size:14 strong:NO muted:YES]];
    [self addSettingsToTitlebar];
    NSStackView *header = [NSStackView stackViewWithViews:@[clock, greeting]]; header.spacing = 16; header.alignment = NSLayoutAttributeCenterY;
    [stack addArrangedSubview:header]; [header.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    self.statusBadge = [self label:@"○ 確認中" size:15 strong:YES muted:NO];
    self.statusLabel = [self label:@"設定を確認しています…" size:13 strong:NO muted:YES];
    self.toggleButton = [self button:@"通知を再開" selector:@selector(toggle:)]; self.toggleButton.toolTip = @"打刻のお知らせを停止・再開します。ポモドーロは続きます";
    NSStackView *next = [self verticalStack:4]; next.detachesHiddenViews = YES;
    self.nextReminderTitle = [self label:@"次のお知らせを確認しています…" size:15 strong:YES muted:NO];
    self.nextReminderDate = [self label:@"" size:18 strong:YES muted:NO]; self.nextReminderDate.hidden = YES;
    self.nextReminderDetail = [self label:@"" size:13 strong:NO muted:YES]; self.nextReminderDetail.hidden = YES;
    [next addArrangedSubview:self.nextReminderTitle]; [next addArrangedSubview:self.nextReminderDate]; [next addArrangedSubview:self.nextReminderDetail];
    ReminderClock *nextClock = [[ReminderClock alloc] init];
    NSView *statusCard = [self summaryCardWithIcon:nextClock content:next actions:nil]; [stack addArrangedSubview:statusCard];
    [statusCard.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    self.pomodoroIllustration = [[PomodoroIllustration alloc] init];
    self.pomodoroTitleLabel = [self label:@"ポモドーロ" size:15 strong:YES muted:NO];
    self.pomodoroModeLabel = [self label:@"" size:12 strong:NO muted:YES];
    self.pomodoroTimerLabel = [self label:@"25:00" size:28 strong:YES muted:NO];
    self.pomodoroTimerLabel.font = [NSFont monospacedDigitSystemFontOfSize:28 weight:NSFontWeightSemibold];
    self.pomodoroDetailLabel = [self label:@"" size:13 strong:NO muted:YES];
    NSView *timerSpacer = [[NSView alloc] init];
    [timerSpacer setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    for (NSView *label in @[self.pomodoroTimerLabel, self.pomodoroModeLabel]) {
        [label setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
        [label setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    NSStackView *timerRow = [NSStackView stackViewWithViews:@[self.pomodoroTimerLabel, self.pomodoroModeLabel, timerSpacer]];
    timerRow.spacing = 8; timerRow.alignment = NSLayoutAttributeCenterY; timerRow.detachesHiddenViews = YES;
    NSStackView *pomodoroText = [self verticalStack:3]; [pomodoroText addArrangedSubview:self.pomodoroTitleLabel]; [pomodoroText addArrangedSubview:timerRow]; [pomodoroText addArrangedSubview:self.pomodoroDetailLabel];
    self.pomodoroPrimaryButton = [self button:@"開始" selector:@selector(pauseOrResumePomodoro:)]; self.pomodoroPrimaryButton.toolTip = @"集中と休憩を交互に始めます";
    [self.pomodoroPrimaryButton.widthAnchor constraintEqualToConstant:84].active = YES;
    self.pomodoroPrimaryButton.bezelColor = [NSColor colorWithName:nil dynamicProvider:^NSColor *(NSAppearance *appearance) {
        __block NSColor *color; [appearance performAsCurrentDrawingAppearance:^{ color = ReminderColor(@"primary"); }]; return color;
    }];
    self.pomodoroStopButton = [self button:@"終了" selector:@selector(stopPomodoro:)]; self.pomodoroStopButton.toolTip = @"ポモドーロを終了し、設定した集中時間に戻します";
    self.pomodoroStopButton.bordered = NO; [self.pomodoroStopButton.widthAnchor constraintEqualToConstant:48].active = YES;
    NSStackView *pomodoroActions = [NSStackView stackViewWithViews:@[self.pomodoroPrimaryButton, self.pomodoroStopButton]]; pomodoroActions.spacing = 12; pomodoroActions.detachesHiddenViews = NO;
    [pomodoroActions.widthAnchor constraintEqualToConstant:144].active = YES;
    NSView *pomodoroCard = [self summaryCardWithIcon:self.pomodoroIllustration content:pomodoroText actions:pomodoroActions]; [stack addArrangedSubview:pomodoroCard]; [pomodoroCard.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    self.pomodoroRemainingSeconds = [self pomodoroFocusMinutes] * 60; [self updatePomodoroUI];
    NSButton *recorder = [self button:@"KING OF TIMEで打刻" selector:@selector(openRecorder:)]; recorder.toolTip = @"アプリ内に公式Myレコーダーを開きます。初回はログインしてください";
    NSButton *help = [self button:@"使い方" selector:@selector(help:)];
    NSStackView *actions = [NSStackView stackViewWithViews:@[recorder, help]]; actions.spacing = 12; [stack addArrangedSubview:actions];
    [self updateManagerLayout]; [self.window center];
    NSImage *appIcon = [[NSImage alloc] initWithContentsOfFile:[[self resources] stringByAppendingPathComponent:@"AppIcon.icns"]];
    [NSApp setApplicationIconImage:appIcon ?: [self clockImage]];
    if (!self.launching) { [self.window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; }
    [self runCommand:@"ensure" input:nil completion:^(BOOL ok, NSString *message) { [self refreshStatus]; }];
    self.overviewTimer = [NSTimer scheduledTimerWithTimeInterval:60 target:self selector:@selector(refreshOverviewTimer:) userInfo:nil repeats:YES];
}
- (NSDateFormatter *)scheduleTimeFormatter:(BOOL)includeDate {
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init]; formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Tokyo"]; formatter.dateFormat = includeDate ? @"yyyy-MM-dd HH:mm" : @"HH:mm"; return formatter;
}
- (NSDatePicker *)schedulePicker:(NSString *)time {
    NSDatePicker *picker = [[NSDatePicker alloc] init]; picker.translatesAutoresizingMaskIntoConstraints = NO;
    picker.datePickerStyle = NSDatePickerStyleTextFieldAndStepper; picker.datePickerElements = NSDatePickerElementFlagHourMinute;
    picker.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"ja_JP"]; picker.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Tokyo"];
    picker.calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian]; picker.calendar.timeZone = picker.timeZone;
    picker.font = [NSFont systemFontOfSize:14]; picker.drawsBackground = YES;
    picker.dateValue = [[self scheduleTimeFormatter:YES] dateFromString:[@"2001-01-01 " stringByAppendingString:time]];
    [NSLayoutConstraint activateConstraints:@[[picker.widthAnchor constraintEqualToConstant:128], [picker.heightAnchor constraintEqualToConstant:30]]];
    return picker;
}
- (void)updateScheduleControls:(id)sender {
    self.scheduleHint.stringValue = @"出勤は予定の5分前、退勤は予定時刻に通知します。\n日本時間で、チェックした曜日に毎週繰り返します。";
    self.scheduleSaveButton.enabled = !self.scheduleBusy;
    self.commonStartPicker.enabled = !self.scheduleBusy; self.commonEndPicker.enabled = !self.scheduleBusy;
    self.applyCommonScheduleButton.enabled = !self.scheduleBusy;
    for (NSUInteger index = 0; index < self.weekdayButtons.count; index++) {
        NSButton *day = self.weekdayButtons[index]; day.enabled = !self.scheduleBusy;
        BOOL enabled = day.enabled && day.state == NSControlStateValueOn;
        self.startPickers[index].enabled = enabled; self.endPickers[index].enabled = enabled;
    }
    [self.scheduleWindow.contentView layoutSubtreeIfNeeded];
    [self.scheduleWindow setContentSize:NSMakeSize(560, ceil(self.scheduleLayout.fittingSize.height + 48))];
}
- (void)applyCommonSchedule:(id)sender {
    for (NSUInteger index = 0; index < self.weekdayButtons.count; index++) {
        self.weekdayButtons[index].state = NSControlStateValueOn;
        self.startPickers[index].dateValue = self.commonStartPicker.dateValue;
        self.endPickers[index].dateValue = self.commonEndPicker.dateValue;
    }
    [self updateScheduleControls:nil];
}
- (void)syncCommonSchedulePickers {
    NSUInteger index = [self.weekdayButtons indexOfObjectPassingTest:^BOOL(NSButton *day, NSUInteger index, BOOL *stop) { return day.state == NSControlStateValueOn; }];
    if (index == NSNotFound) index = 0;
    self.commonStartPicker.dateValue = self.startPickers[index].dateValue;
    self.commonEndPicker.dateValue = self.endPickers[index].dateValue;
}
- (void)configureSchedule:(id)sender {
    if (!self.scheduleWindow) {
        self.scheduleWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,560,536) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
        self.scheduleWindow.title = @"通知の予定を設定"; self.scheduleWindow.releasedWhenClosed = NO; [self.scheduleWindow center];
        ReminderCard *background = [[ReminderCard alloc] init]; background.canvas = YES; self.scheduleWindow.contentView = background;
        NSStackView *stack = [self verticalStack:16]; self.scheduleLayout = stack; stack.detachesHiddenViews = YES; [self.scheduleWindow.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:self.scheduleWindow.contentView.leadingAnchor constant:24],
            [stack.trailingAnchor constraintEqualToAnchor:self.scheduleWindow.contentView.trailingAnchor constant:-24],
            [stack.topAnchor constraintEqualToAnchor:self.scheduleWindow.contentView.topAnchor constant:24],
            [stack.bottomAnchor constraintLessThanOrEqualToAnchor:self.scheduleWindow.contentView.bottomAnchor constant:-24]
        ]];
        [stack addArrangedSubview:[self label:@"月〜金の出勤・退勤時刻" size:18 strong:YES muted:NO]];
        NSStackView *common = [self verticalStack:8];
        [common addArrangedSubview:[self label:@"共通の時刻" size:13 strong:YES muted:YES]];
        self.commonStartPicker = [self schedulePicker:@"09:45"]; self.commonStartPicker.accessibilityLabel = @"共通の出勤予定時刻";
        self.commonEndPicker = [self schedulePicker:@"18:45"]; self.commonEndPicker.accessibilityLabel = @"共通の退勤予定時刻";
        self.applyCommonScheduleButton = [self button:@"月〜金に適用" selector:@selector(applyCommonSchedule:)]; self.applyCommonScheduleButton.toolTip = @"入力した時刻を月〜金に反映し、すべての曜日を通知対象にします";
        NSTextField *commonStartLabel = [self label:@"出勤予定" size:12 strong:YES muted:YES];
        NSTextField *commonEndLabel = [self label:@"退勤予定" size:12 strong:YES muted:YES];
        NSStackView *commonStartField = [self verticalStack:4]; [commonStartField addArrangedSubview:commonStartLabel]; [commonStartField addArrangedSubview:self.commonStartPicker];
        NSStackView *commonEndField = [self verticalStack:4]; [commonEndField addArrangedSubview:commonEndLabel]; [commonEndField addArrangedSubview:self.commonEndPicker];
        [self.applyCommonScheduleButton.widthAnchor constraintEqualToConstant:124].active = YES;
        NSView *buttonSpacer = [NSView new];
        NSStackView *applyField = [self verticalStack:4]; [applyField addArrangedSubview:buttonSpacer]; [applyField addArrangedSubview:self.applyCommonScheduleButton];
        NSStackView *commonFields = [NSStackView stackViewWithViews:@[commonStartField, commonEndField, applyField]];
        [buttonSpacer.heightAnchor constraintEqualToAnchor:commonStartLabel.heightAnchor].active = YES;
        commonFields.spacing = 16; commonFields.alignment = NSLayoutAttributeTop; [common addArrangedSubview:commonFields];
        NSView *commonCard = [self card:common]; [stack addArrangedSubview:commonCard]; [commonCard.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        NSStackView *weekly = [self verticalStack:12];
        NSTextField *dayHeader = [self label:@"通知する曜日" size:13 strong:YES muted:YES]; [dayHeader.widthAnchor constraintEqualToConstant:96].active = YES;
        NSTextField *startHeader = [self label:@"出勤予定" size:13 strong:YES muted:YES]; [startHeader.widthAnchor constraintEqualToConstant:128].active = YES;
        NSTextField *endHeader = [self label:@"退勤予定" size:13 strong:YES muted:YES]; [endHeader.widthAnchor constraintEqualToConstant:128].active = YES;
        NSStackView *columns = [NSStackView stackViewWithViews:@[dayHeader, startHeader, endHeader]]; columns.spacing = 24; [weekly addArrangedSubview:columns];
        NSMutableArray *days = [NSMutableArray array], *starts = [NSMutableArray array], *ends = [NSMutableArray array];
        for (NSString *name in @[@"月曜日", @"火曜日", @"水曜日", @"木曜日", @"金曜日"]) {
            NSButton *day = [NSButton checkboxWithTitle:name target:self action:@selector(updateScheduleControls:)]; day.font = [NSFont systemFontOfSize:14]; day.state = NSControlStateValueOn;
            [day.widthAnchor constraintEqualToConstant:96].active = YES;
            NSDatePicker *start = [self schedulePicker:@"09:45"], *end = [self schedulePicker:@"18:45"];
            start.accessibilityLabel = [name stringByAppendingString:@"の出勤予定時刻"]; end.accessibilityLabel = [name stringByAppendingString:@"の退勤予定時刻"];
            NSStackView *row = [NSStackView stackViewWithViews:@[day, start, end]]; row.spacing = 24; row.alignment = NSLayoutAttributeCenterY;
            [weekly addArrangedSubview:row]; [days addObject:day]; [starts addObject:start]; [ends addObject:end];
        }
        self.weekdayButtons = days; self.startPickers = starts; self.endPickers = ends;
        self.weeklySettingsCard = [self card:weekly]; [stack addArrangedSubview:self.weeklySettingsCard]; [self.weeklySettingsCard.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        self.scheduleHint = [self label:@"" size:12 strong:NO muted:YES]; [stack addArrangedSubview:self.scheduleHint];
        [self.scheduleHint.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        self.scheduleSaveButton = [self button:@"保存して開始" selector:@selector(saveSchedule:)]; [self.buttons removeObject:self.scheduleSaveButton];
        [stack addArrangedSubview:self.scheduleSaveButton];
    }
    [self.scheduleWindow makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    self.scheduleBusy = YES; [self updateScheduleControls:nil];
    [self runCommand:@"schedule" input:nil completion:^(BOOL ok, NSString *text) {
        self.scheduleBusy = NO;
        NSDictionary *schedule = ok ? [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
        if ([schedule isKindOfClass:NSDictionary.class]) {
            NSArray *rows = schedule[@"weekdays"];
            if ([rows isKindOfClass:NSArray.class] && rows.count == 5) for (NSUInteger index = 0; index < 5; index++) {
                NSDictionary *row = rows[index]; self.weekdayButtons[index].state = [row[@"enabled"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
                self.startPickers[index].dateValue = [[self scheduleTimeFormatter:YES] dateFromString:[@"2001-01-01 " stringByAppendingString:row[@"start"]]];
                self.endPickers[index].dateValue = [[self scheduleTimeFormatter:YES] dateFromString:[@"2001-01-01 " stringByAppendingString:row[@"end"]]];
            }
            [self syncCommonSchedulePickers];
        } else [self showMessage:ok ? @"予定の設定を読み取れませんでした。" : text];
        [self updateScheduleControls:nil];
    }];
}
- (void)saveSchedule:(id)sender {
    NSMutableArray *days = [NSMutableArray array]; NSDateFormatter *formatter = [self scheduleTimeFormatter:NO];
    for (NSUInteger index = 0; index < 5; index++) [days addObject:@{
        @"day": @(index + 1), @"enabled": self.weekdayButtons[index].state == NSControlStateValueOn ? @YES : @NO,
        @"start": [formatter stringFromDate:self.startPickers[index].dateValue], @"end": [formatter stringFromDate:self.endPickers[index].dateValue]
    }];
    NSDictionary *schedule = @{@"mode": @"weekly", @"weekdays": days};
    NSString *temporary = TemporaryJSONFile(schedule, @"tokitomo-settings-");
    if (!temporary) { [self showMessage:@"予定を保存できませんでした。"]; return; }
    self.scheduleBusy = YES; [self updateScheduleControls:nil];
    [self runCommand:@"configure-schedule" input:temporary completion:^(BOOL ok, NSString *message) {
        unlink(temporary.fileSystemRepresentation); self.scheduleBusy = NO; [self updateScheduleControls:nil];
        if (ok) [self.scheduleWindow orderOut:nil];
        [self showMessage:message]; [self refreshStatus];
    }];
}
- (void)toggle:(id)sender {
    NSString *command = [self.toggleButton.title isEqualToString:@"通知を停止"] ? @"stop" : @"start";
    [self runCommand:command input:nil completion:^(BOOL ok, NSString *message) {
        if (ok && [command isEqualToString:@"stop"]) for (ReminderController *notification in self.notifications.allValues) [notification closeNotification:nil];
        [self showMessage:message]; [self refreshStatus];
    }];
}
- (NSUserDefaults *)recorderPreferences { return [[NSUserDefaults alloc] initWithSuiteName:@"com.outlook-attendance-reminder.recorder"]; }
- (NSURL *)recorderURL {
    NSUserDefaults *prefs = [self recorderPreferences];
    NSString *server = [prefs stringForKey:@"server"];
    if (![@[@"s2", @"s3", @"s4"] containsObject:server]) server = @"s2";
    NSString *path = [prefs boolForKey:@"saml"] ? @"recorder2" : @"recorder";
    return [NSURL URLWithString:[NSString stringWithFormat:@"https://%@.ta.kingoftime.jp/independent/%@/personal/", server, path]];
}
- (void)configureRecorder:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init]; alert.messageText = @"Myレコーダーの接続設定"; alert.icon = [self clockImage];
    alert.informativeText = @"普段使うMyレコーダーのURLを見て選んでください。\nパスワードやAPIトークンはここでは入力しません。";
    NSUserDefaults *prefs = [self recorderPreferences];
    NSStackView *fields = [self verticalStack:12]; fields.frame = NSMakeRect(0,0,320,104);
    NSPopUpButton *server = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,0,320,28) pullsDown:NO];
    [server addItemsWithTitles:@[@"s2.ta.kingoftime.jp", @"s3.ta.kingoftime.jp", @"s4.ta.kingoftime.jp"]];
    NSInteger index = [@[@"s2", @"s3", @"s4"] indexOfObject:[prefs stringForKey:@"server"] ?: @"s2"];
    [server selectItemAtIndex:index == NSNotFound ? 0 : index]; server.accessibilityLabel = @"KING OF TIMEのサーバー";
    NSPopUpButton *auth = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0,0,320,28) pullsDown:NO];
    [auth addItemsWithTitles:@[@"通常ログイン（/recorder/）", @"SAML・SSO（/recorder2/）"]];
    [auth selectItemAtIndex:[prefs boolForKey:@"saml"] ? 1 : 0]; auth.accessibilityLabel = @"ログイン方式";
    [fields addArrangedSubview:server]; [fields addArrangedSubview:auth]; alert.accessoryView = fields;
    [alert addButtonWithTitle:@"保存して開く"]; [alert addButtonWithTitle:@"キャンセル"];
    NSWindow *parent = self.recorderWebView.window ?: self.window;
    [alert beginSheetModalForWindow:parent completionHandler:^(NSModalResponse response) {
        if (response != NSAlertFirstButtonReturn) return;
        [prefs setObject:@[@"s2", @"s3", @"s4"][(NSUInteger)server.indexOfSelectedItem] forKey:@"server"];
        [prefs setBool:auth.indexOfSelectedItem == 1 forKey:@"saml"];
        [self showRecorder];
    }];
}
- (void)openRecorder:(id)sender {
    if (![[self recorderPreferences] stringForKey:@"server"]) [self configureRecorder:sender];
    else [self showRecorder];
}
- (NSString *)blockedPunchLabel {
    if (!self.notificationMode || self.recorderShowsBothPunches) return nil;
    if ([self.kind isEqualToString:@"start"]) return @"退勤";
    if ([self.kind isEqualToString:@"end"]) return @"出勤";
    return nil;
}
- (NSString *)javaScriptStringLiteral:(NSString *)value {
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[value ?: @""] options:0 error:nil];
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (json.length < 2) return @"\"\"";
    return [json substringWithRange:NSMakeRange(1, json.length - 2)];
}
- (NSString *)punchLockScript {
    return @"(function(){"
    "if(window.__kotPunchLockInstalled)return;"
    "window.__kotPunchLockInstalled=true;"
    "function currentLock(){return window.__kotPunchLock==='出勤'||window.__kotPunchLock==='退勤'?window.__kotPunchLock:'';}"
    "function normalized(value){return String(value||'').replace(/\\s+/g,'');}"
    "function remember(el,label){if(label==='出勤'||label==='退勤')el.setAttribute('data-kot-punch-label',label);return label;}"
    "function wordLabel(text){"
    "text=normalized(text);"
    "if(!text)return '';"
    "var hasIn=text.indexOf('出勤')!==-1,hasOut=text.indexOf('退勤')!==-1;"
    "if(hasIn&&!hasOut)return '出勤';"
    "if(hasOut&&!hasIn)return '退勤';"
    "return '';"
    "}"
    "function labelOf(el){"
    "var stored=el.getAttribute('data-kot-punch-label');"
    "if(stored==='出勤'||stored==='退勤')return stored;"
    "var text=normalized(el.innerText||el.textContent||el.value||el.getAttribute('aria-label')||'');"
    "if(text==='出勤'||text==='退勤')return remember(el,text);"
    "if(!text||text.length>8)return '';"
    "if(text.indexOf('出勤')===0&&text.indexOf('退勤')===-1)return remember(el,'出勤');"
    "if(text.indexOf('退勤')===0&&text.indexOf('出勤')===-1)return remember(el,'退勤');"
    "return '';"
    "}"
    "function tileText(el){"
    "var text=normalized(el.innerText||el.textContent||el.value||(el.getAttribute&&el.getAttribute('aria-label'))||'');"
    "if(!el.querySelectorAll)return text;"
    "var nodes=el.querySelectorAll('input,button');"
    "for(var i=0;i<nodes.length;i++)text+=normalized(nodes[i].value||nodes[i].innerText||nodes[i].textContent||nodes[i].getAttribute('aria-label')||'');"
    "return text;"
    "}"
    "function tileLabel(el,settingName){"
    "var stored=el.getAttribute('data-kot-punch-label');"
    "if(stored==='出勤'||stored==='退勤')return stored;"
    "var fromName=wordLabel(settingName);"
    "if(fromName)return remember(el,fromName);"
    "var fromText=wordLabel(tileText(el));"
    "if(fromText)return remember(el,fromText);"
    "return '';"
    "}"
    "function settingNames(){"
    "try{"
    "var setting=window.getObject&&window.getObject('SETTING');"
    "var list=setting&&setting.timerecorder&&setting.timerecorder.record_button;"
    "if(!list||!list.length)return [];"
    "var names=[];"
    "for(var i=0;i<list.length;i++)names.push(list[i]&&list[i].name);"
    "return names;"
    "}catch(e){return [];}"
    "}"
    "function findButtonsBox(root){"
    "if(!root||!root.querySelector)return null;"
    "var box=root.querySelector('#buttons');"
    "if(box)return box;"
    "var all=root.querySelectorAll('*');"
    "for(var i=0;i<all.length;i++)if(all[i].shadowRoot){var nested=findButtonsBox(all[i].shadowRoot);if(nested)return nested;}"
    "return null;"
    "}"
    "function punchBox(){"
    "var box=findButtonsBox(document);"
    "if(box)return box;"
    "var named=window.buttons;"
    "return named&&named.nodeType===1?named:null;"
    "}"
    "function hide(el){"
    "el.hidden=true;"
    "el.style.setProperty('display','none','important');"
    "el.setAttribute('disabled','disabled');"
    "el.setAttribute('inert','');"
    "el.setAttribute('aria-hidden','true');"
    "el.setAttribute('tabindex','-1');"
    "el.setAttribute('data-kot-punch-hidden','1');"
    "}"
    "function show(el){"
    "el.hidden=false;"
    "el.style.removeProperty('display');"
    "el.removeAttribute('disabled');"
    "el.removeAttribute('inert');"
    "el.removeAttribute('aria-hidden');"
    "if(el.getAttribute('tabindex')==='-1')el.removeAttribute('tabindex');"
    "el.removeAttribute('data-kot-punch-hidden');"
    "}"
    "function controls(root,out){"
    "if(!root||!root.querySelectorAll)return;"
    "var nodes=root.querySelectorAll('button, a, input, [role=\"button\"]');"
    "for(var i=0;i<nodes.length;i++)out.push(nodes[i]);"
    "var all=root.querySelectorAll('*');"
    "for(var j=0;j<all.length;j++)if(all[j].shadowRoot)controls(all[j].shadowRoot,out);"
    "}"
    "function ensureStyle(){"
    "if(document.getElementById('kot-punch-lock-style'))return;"
    "var style=document.createElement('style');"
    "style.id='kot-punch-lock-style';"
    "style.textContent='[data-kot-punch-hidden=\"1\"]{display:none !important;}';"
    "(document.head||document.documentElement).appendChild(style);"
    "}"
    "function targets(){"
    "var found=[],box=punchBox();"
    "if(box&&box.children){"
    "var names=settingNames();"
    "for(var i=0;i<box.children.length;i++)found.push({el:box.children[i],label:tileLabel(box.children[i],names[i])});"
    "}"
    "var controlsFound=[];"
    "controls(document,controlsFound);"
    "for(var j=0;j<controlsFound.length;j++){"
    "var el=controlsFound[j];"
    "if(box&&box.contains&&box.contains(el))continue;"
    "found.push({el:el,label:labelOf(el)});"
    "}"
    "return found;"
    "}"
    "function applyDom(){"
    "ensureStyle();"
    "var lock=currentLock(),found=targets();"
    "for(var i=0;i<found.length;i++){"
    "var el=found[i].el,label=found[i].label;"
    "if(lock&&label===lock)hide(el);"
    "else if(el.getAttribute('data-kot-punch-hidden')==='1')show(el);"
    "}"
    "}"
    "function broadcast(){"
    "var lock=currentLock(),frames=document.querySelectorAll('iframe');"
    "for(var i=0;i<frames.length;i++){"
    "try{frames[i].contentWindow.postMessage({source:'kot-punch-lock',lock:lock},'*');}catch(e){}"
    "}"
    "}"
    "window.__kotApplyPunchLock=function(notify){applyDom();if(notify!==false)broadcast();};"
    "window.addEventListener('message',function(event){"
    "var data=event.data;"
    "if(!data||data.source!=='kot-punch-lock')return;"
    "if(data.lock!=='出勤'&&data.lock!=='退勤'&&data.lock!=='')return;"
    "if(window.__kotPunchLock===data.lock)return;"
    "window.__kotPunchLock=data.lock;"
    "window.__kotApplyPunchLock(true);"
    "});"
    "function blockEvent(event){"
    "var node=event.target;"
    "while(node&&node!==document){"
    "if(node.getAttribute&&node.getAttribute('data-kot-punch-hidden')==='1'){event.preventDefault();event.stopPropagation();return;}"
    "node=node.parentNode||(node.getRootNode&&node.getRootNode().host);"
    "}"
    "}"
    "['click','pointerdown','pointerup','mousedown','mouseup','touchstart','keydown'].forEach(function(type){window.addEventListener(type,blockEvent,true);});"
    "var scheduled=false;"
    "var observer=new MutationObserver(function(){"
    "if(scheduled)return;"
    "scheduled=true;"
    "requestAnimationFrame(function(){scheduled=false;applyDom();});"
    "});"
    "function start(){"
    "window.__kotApplyPunchLock(true);"
    "if(document.documentElement)observer.observe(document.documentElement,{childList:true,subtree:true,characterData:true});"
    "}"
    "if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start);"
    "else start();"
    "})();";
}
- (void)installPunchLockScript {
    WKUserContentController *controller = self.recorderWebView.configuration.userContentController;
    if (!controller) return;
    [controller removeAllUserScripts];
    if (!self.notificationMode) return;
    NSString *source = [NSString stringWithFormat:@"window.__kotPunchLock=%@;\n%@", [self javaScriptStringLiteral:[self blockedPunchLabel] ?: @""], [self punchLockScript]];
    WKUserScript *script = [[WKUserScript alloc] initWithSource:source injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO];
    [controller addUserScript:script];
}
- (void)applyPunchLock {
    if (!self.notificationMode) return;
    NSString *blocked = [self blockedPunchLabel];
    if (self.showBothPunchesButton) self.showBothPunchesButton.enabled = blocked != nil;
    if (self.recorderStatus) {
        if (blocked) self.recorderStatus.stringValue = [NSString stringWithFormat:@"%@ボタンは表示していません。「両方表示」で出せます。", blocked];
        else if (self.recorderShowsBothPunches) self.recorderStatus.stringValue = @"出勤と退勤の両方を表示しています。";
        else self.recorderStatus.stringValue = @"公式画面でログインし、出勤・退勤ボタンを押してください。";
    }
    if (!self.recorderWebView) return;
    NSString *script = [NSString stringWithFormat:@"window.__kotPunchLock=%@; if (window.__kotApplyPunchLock) window.__kotApplyPunchLock(true);", [self javaScriptStringLiteral:blocked ?: @""]];
    [self.recorderWebView evaluateJavaScript:script completionHandler:nil];
}
- (void)showBothPunches:(id)sender {
    self.recorderShowsBothPunches = YES;
    [self installPunchLockScript];
    [self applyPunchLock];
}
- (NSStackView *)recorderPanel:(CGFloat)minimumHeight {
    NSStackView *panel = [self verticalStack:12];
    self.recorderStatus = [self label:@"Myレコーダーを開いています…" size:13 strong:NO muted:YES];
    [panel addArrangedSubview:self.recorderStatus];
    [self.recorderStatus.widthAnchor constraintEqualToAnchor:panel.widthAnchor].active = YES;
    NSButton *reload = [self button:@"再読み込み" selector:@selector(reloadRecorder:)]; reload.toolTip = @"公式の打刻画面を読み込み直します";
    NSButton *settings = [self button:@"接続設定" selector:@selector(configureRecorder:)]; settings.toolTip = @"KING OF TIMEのサーバーとログイン方式を選びます";
    NSButton *browser = [self button:@"ブラウザで開く" selector:@selector(openRecorderInBrowser:)]; browser.toolTip = @"公式Myレコーダーを既定のブラウザで開きます";
    NSMutableArray<NSButton *> *tools = [NSMutableArray arrayWithObjects:reload, settings, browser, nil];
    if (self.notificationMode) {
        self.showBothPunchesButton = [self button:@"両方表示" selector:@selector(showBothPunches:)];
        self.showBothPunchesButton.toolTip = @"隠している出勤・退勤ボタンを表示します";
        self.showBothPunchesButton.enabled = [self blockedPunchLabel] != nil;
        [tools addObject:self.showBothPunchesButton];
    }
    NSStackView *toolbar = [NSStackView stackViewWithViews:tools];
    toolbar.spacing = 12; [panel addArrangedSubview:toolbar];
    // All windows live in the main app, so WebKit shares its persistent session.
    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    configuration.websiteDataStore = WKWebsiteDataStore.defaultDataStore;
    self.recorderWebView = [[WKWebView alloc] initWithFrame:NSZeroRect configuration:configuration];
    self.recorderWebView.navigationDelegate = self; self.recorderWebView.UIDelegate = self;
    self.recorderWebView.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addArrangedSubview:self.recorderWebView];
    [self.recorderWebView.widthAnchor constraintEqualToAnchor:panel.widthAnchor].active = YES;
    [self.recorderWebView.heightAnchor constraintGreaterThanOrEqualToConstant:minimumHeight].active = YES;
    [self.recorderWebView setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
    [self.recorderWebView setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
    [panel setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
    return panel;
}
- (void)loadRecorder {
    [self installPunchLockScript];
    if (self.notificationMode) [self applyPunchLock];
    else self.recorderStatus.stringValue = @"公式画面でログインし、出勤・退勤ボタンを押してください。";
    [self.recorderWebView loadRequest:[NSURLRequest requestWithURL:[self recorderURL]]];
}
- (void)showRecorder {
    if (self.notificationMode) { if (self.notificationRecorderOpen) [self loadRecorder]; return; }
    if (!self.recorderWindow) {
        self.recorderWindow = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,600,720) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        self.recorderWindow.title = @"KING OF TIME · Myレコーダー"; self.recorderWindow.releasedWhenClosed = NO;
        self.recorderWindow.contentMinSize = NSMakeSize(520, 540); [self.recorderWindow center];
        NSStackView *stack = [self verticalStack:12]; [self.recorderWindow.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:self.recorderWindow.contentView.leadingAnchor constant:16],
            [stack.trailingAnchor constraintEqualToAnchor:self.recorderWindow.contentView.trailingAnchor constant:-16],
            [stack.topAnchor constraintEqualToAnchor:self.recorderWindow.contentView.topAnchor constant:16],
            [stack.bottomAnchor constraintEqualToAnchor:self.recorderWindow.contentView.bottomAnchor constant:-16]
        ]];
        NSStackView *panel = [self recorderPanel:400]; [stack addArrangedSubview:panel];
        [panel.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    [self.recorderWindow makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    [self loadRecorder];
}
- (void)reloadRecorder:(id)sender { [self.recorderWebView reload]; }
- (void)openRecorderInBrowser:(id)sender { [[NSWorkspace sharedWorkspace] openURL:[self recorderURL]]; }
- (void)webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler {
    NSString *scheme = action.request.URL.scheme.lowercaseString;
    decisionHandler([scheme isEqualToString:@"https"] || [action.request.URL.absoluteString isEqualToString:@"about:blank"] ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (WKWebView *)webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration forNavigationAction:(WKNavigationAction *)action windowFeatures:(WKWindowFeatures *)features {
    if (!action.targetFrame && [action.request.URL.scheme.lowercaseString isEqualToString:@"https"]) [webView loadRequest:action.request];
    return nil;
}
- (void)webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation { [self applyPunchLock]; }
- (void)webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    if (error.code != NSURLErrorCancelled) self.recorderStatus.stringValue = @"表示できませんでした。接続設定を確認するか、ブラウザで開いてください。";
}
- (void)webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
    [self webView:webView didFailProvisionalNavigation:navigation withError:error];
}
- (NSAlert *)websiteDialog:(NSString *)message frame:(WKFrameInfo *)frame {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"%@ からの確認", frame.request.URL.host ?: @"Myレコーダー"];
    alert.informativeText = message.length > 2000 ? [message substringToIndex:2000] : message;
    return alert;
}
- (void)webView:(WKWebView *)webView runJavaScriptAlertPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(void))completionHandler {
    NSAlert *alert = [self websiteDialog:message frame:frame]; [alert addButtonWithTitle:@"OK"];
    [alert beginSheetModalForWindow:webView.window completionHandler:^(NSModalResponse response) { completionHandler(); }];
}
- (void)webView:(WKWebView *)webView runJavaScriptConfirmPanelWithMessage:(NSString *)message initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(BOOL))completionHandler {
    NSAlert *alert = [self websiteDialog:message frame:frame];
    [alert addButtonWithTitle:@"OK"]; [alert addButtonWithTitle:@"キャンセル"];
    [alert beginSheetModalForWindow:webView.window completionHandler:^(NSModalResponse response) { completionHandler(response == NSAlertFirstButtonReturn); }];
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView {
    self.recorderStatus.stringValue = @"画面の読み込みが停止しました。「再読み込み」で開き直してください。";
}
- (void)help:(id)sender {
    [self showMessage:@"右上の歯車から設定を開き、「通知の予定を設定」で月〜金の出勤・退勤時刻を入力してください。出勤は5分前、退勤は予定時刻に通知します。通知の停止・再開と表示テストも設定から行えます。\n\n設定の「MTGのお知らせ」で「通知を開始」を押し、OutlookのICSリンクと自分のメールアドレスを登録します。Macに同期したExchange予定表も選べます。「表示位置」で右上のバナーか、確認するまで残る画面中央の通知を選べます。「表示をテスト」でサンプルを確認できます。自分以外の参加者がいる予定を開始5分前に通知します。スリープ中に通知時刻を過ぎた場合は、復帰後もMTGの終了前なら一度だけ通知します。Room・会議室は参加者に含めません。ICSに出席者欄がない場合は、Teamsリンクのある予定や「通知する件名を設定」に一致する予定も通知します。\n\nポモドーロは「開始」で集中と休憩を繰り返します。各モードは、お知らせの「続ける」を押してからタイマーが始まります。「一時停止」「再開」で中断・再開し、「終了」で止められます。時間の変更は設定の「ポモドーロ」から行います。\n\n「KING OF TIMEで打刻」や通知の「打刻画面を開く」から、公式の打刻画面を表示します。まだ仕事中なら通知の再通知を選べます。"];
}
- (NSString *)reminderMessage {
    NSString *message = @"表示テストです。再通知は予約しません。\n「打刻画面を開く」で実際のKING OF TIMEを表示します。";
    if (!self.testMode) {
        NSString *root = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/OutlookAttendanceReminder"];
        NSString *filename = [NSString stringWithFormat:@"calendar-%@.txt", self.kind];
        message = [NSString stringWithContentsOfFile:[root stringByAppendingPathComponent:filename] encoding:NSUTF8StringEncoding error:nil] ?: @"KING OF TIMEで打刻を確認してください。";
        if (self.repeated) {
            message = [message stringByReplacingOccurrencesOfString:@"の5分前です。" withString:@"の打刻リマインダーです。"];
            message = [message stringByReplacingOccurrencesOfString:@"の時刻になりました。" withString:@"の打刻リマインダーです。"];
        }
    }
    return message.length > 2000 ? [message substringToIndex:2000] : message;
}
- (BOOL)remindersEnabled {
    NSString *file = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/OutlookAttendanceReminder/preferences.json"];
    NSData *data = [NSData dataWithContentsOfFile:file];
    id prefs = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return ![prefs isKindOfClass:NSDictionary.class] || ![prefs[@"enabled"] isEqual:@NO];
}
- (void)checkEnabled:(NSTimer *)timer {
    if (![self remindersEnabled]) [self closeNotification:nil];
}
- (void)presentReminderKind:(NSString *)kind test:(BOOL)test {
    if (!test && ![self remindersEnabled]) return;
    if (!self.notifications) self.notifications = [NSMutableDictionary dictionary];
    NSString *key = test ? @"test" : kind;
    ReminderController *controller = self.notifications[key];
    if (!controller) {
        controller = [[ReminderController alloc] init]; controller.owner = self;
        controller.notificationMode = YES; controller.kind = kind; controller.testMode = test;
        self.notifications[key] = controller;
    }
    [controller.reminderTimer invalidate]; controller.reminderTimer = nil; controller.repeated = NO;
    [controller showNotification];
}
- (void)testReminder:(id)sender { [self presentReminderKind:@"end" test:YES]; }
- (void)updateNotificationRecorderLayout {
    self.notificationRecorderPanel.hidden = !self.notificationRecorderOpen;
    self.notificationRecorderButton.title = self.notificationRecorderOpen ? @"打刻画面を閉じる" : @"打刻画面を開く";
    self.notificationRecorderButton.toolTip = self.notificationRecorderOpen ? @"打刻画面を隠し、小さな通知に戻します" : @"KING OF TIMEを表示します。この通知では、もう一方の打刻ボタンを隠します";
    self.notificationFillConstraint.active = self.notificationRecorderOpen;
    if (!self.notificationLayout) return;
    [self.window.contentView layoutSubtreeIfNeeded];
    NSSize size = self.notificationRecorderOpen ? NSMakeSize(640, 800) : NSMakeSize(560, ceil(self.notificationLayout.fittingSize.height + 32));
    self.window.contentMinSize = self.notificationRecorderOpen ? NSMakeSize(580, 620) : NSMakeSize(560, size.height);
    NSRect frame = [self.window frameRectForContentRect:NSMakeRect(0, 0, size.width, size.height)];
    NSRect visible = (self.window.screen ?: NSScreen.mainScreen).visibleFrame;
    frame.origin = NSMakePoint(round(NSMidX(visible) - frame.size.width / 2), round(NSMidY(visible) - frame.size.height / 2));
    frame.origin.x = MAX(NSMinX(visible), MIN(frame.origin.x, NSMaxX(visible) - frame.size.width));
    frame.origin.y = MAX(NSMinY(visible), MIN(frame.origin.y, NSMaxY(visible) - frame.size.height));
    [self.window setFrame:frame display:self.window.visible];
}
- (void)hideNotificationRecorder {
    self.notificationRecorderOpen = NO;
    self.recorderShowsBothPunches = NO;
    [self.recorderWebView stopLoading];
    if (self.showBothPunchesButton) self.showBothPunchesButton.enabled = [self blockedPunchLabel] != nil;
    [self updateNotificationRecorderLayout];
}
- (void)toggleNotificationRecorder:(id)sender {
    if (self.notificationRecorderOpen) { [self hideNotificationRecorder]; return; }
    if (!self.testMode && ![self remindersEnabled]) { [self closeNotification:nil]; return; }
    if (!self.notificationRecorderPanel) {
        self.notificationRecorderPanel = [self recorderPanel:320];
        [self.notificationLayout insertArrangedSubview:self.notificationRecorderPanel atIndex:2];
        [self.notificationRecorderPanel.widthAnchor constraintEqualToAnchor:self.notificationLayout.widthAnchor].active = YES;
    }
    self.notificationRecorderOpen = YES; [self updateNotificationRecorderLayout];
    [self openRecorder:nil];
}
- (void)closeNotification:(id)sender {
    [self.reminderTimer invalidate]; self.reminderTimer = nil;
    [self.enabledTimer invalidate]; self.enabledTimer = nil;
    if (self.window.attachedSheet) [self.window endSheet:self.window.attachedSheet returnCode:NSModalResponseCancel];
    self.showingAlert = NO; [self.window orderOut:nil];
    [self hideNotificationRecorder];
}
- (BOOL)windowShouldClose:(NSWindow *)sender {
    if (self.notificationMode) { [self closeNotification:nil]; return NO; }
    return YES;
}
- (void)snoozeNotification:(id)sender {
    if (self.testMode) {
        NSAlert *alert = [[NSAlert alloc] init]; alert.icon = [self clockImage];
        alert.messageText = @"再通知の表示テスト";
        alert.informativeText = [NSString stringWithFormat:@"%@を選択しました。\n実際の再通知は予約しません。", self.snoozeChoice.titleOfSelectedItem];
        [alert addButtonWithTitle:@"閉じる"]; [alert beginSheetModalForWindow:self.window completionHandler:nil]; return;
    }
    NSInteger selected = self.snoozeChoice.indexOfSelectedItem;
    NSArray<NSNumber *> *durations = @[@600, @1800, @3600, @7200];
    [self.reminderTimer invalidate]; self.repeated = YES;
    self.reminderTimer = [NSTimer scheduledTimerWithTimeInterval:durations[(NSUInteger)MAX(0, MIN(selected, 3))].doubleValue target:self selector:@selector(reminderTimerFired:) userInfo:nil repeats:NO];
    self.showingAlert = NO; [self.window orderOut:nil];
    [self hideNotificationRecorder];
}
- (void)showNotification {
    if (!self.testMode && ![self remindersEnabled]) { [self closeNotification:nil]; return; }
    if (!self.window) {
        self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,640,800) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
        self.window.title = self.testMode ? @"リマインダー表示テスト" : ([self.kind isEqualToString:@"start"] ? @"出勤リマインダー" : @"退勤リマインダー");
        self.window.releasedWhenClosed = NO; self.window.delegate = self;
        [self.window center];
        ReminderCard *background = [[ReminderCard alloc] init]; background.canvas = YES; self.window.contentView = background;
        NSStackView *stack = [self verticalStack:16]; self.notificationLayout = stack; stack.detachesHiddenViews = YES; [self.window.contentView addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:self.window.contentView.leadingAnchor constant:16],
            [stack.trailingAnchor constraintEqualToAnchor:self.window.contentView.trailingAnchor constant:-16],
            [stack.topAnchor constraintEqualToAnchor:self.window.contentView.topAnchor constant:16],
            [stack.bottomAnchor constraintLessThanOrEqualToAnchor:self.window.contentView.bottomAnchor constant:-16]
        ]];
        self.notificationFillConstraint = [stack.bottomAnchor constraintEqualToAnchor:self.window.contentView.bottomAnchor constant:-16];
        ReminderClock *clock = [[ReminderClock alloc] init]; clock.translatesAutoresizingMaskIntoConstraints = NO;
        clock.accessibilityLabel = @"笑顔の時計"; clock.accessibilityRole = NSAccessibilityImageRole;
        [NSLayoutConstraint activateConstraints:@[[clock.widthAnchor constraintEqualToConstant:48], [clock.heightAnchor constraintEqualToConstant:48]]];
        NSStackView *text = [self verticalStack:8];
        [text addArrangedSubview:[self label:self.testMode ? @"リマインダー表示テスト" : @"打刻しましょう！" size:18 strong:YES muted:NO]];
        self.reminderLabel = [self label:[self reminderMessage] size:13 strong:NO muted:YES]; [text addArrangedSubview:self.reminderLabel];
        NSStackView *header = [NSStackView stackViewWithViews:@[clock, text]]; header.spacing = 16; header.alignment = NSLayoutAttributeTop;
        [self.reminderLabel.widthAnchor constraintEqualToAnchor:text.widthAnchor].active = YES;
        NSView *card = [self card:header]; [stack addArrangedSubview:card]; [card.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
        self.notificationRecorderButton = [self button:@"打刻画面を開く" selector:@selector(toggleNotificationRecorder:)];
        [stack addArrangedSubview:self.notificationRecorderButton];
        self.snoozeChoice = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO]; self.snoozeChoice.translatesAutoresizingMaskIntoConstraints = NO;
        [self.snoozeChoice addItemsWithTitles:@[@"10分後", @"30分後", @"1時間後", @"2時間後"]];
        self.snoozeChoice.accessibilityLabel = @"再通知までの時間"; self.snoozeChoice.toolTip = @"まだ仕事中なら、次の通知までの時間を選べます";
        self.snoozeChoice.controlSize = NSControlSizeLarge; self.snoozeChoice.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold]; self.snoozeChoice.contentTintColor = ReminderColor(@"primary");
        [self.snoozeChoice.widthAnchor constraintEqualToConstant:152].active = YES;
        NSStackView *snoozeControls = [self verticalStack:5];
        [snoozeControls addArrangedSubview:[self label:@"再通知までの時間" size:12 strong:YES muted:NO]];
        [snoozeControls addArrangedSubview:self.snoozeChoice];
        ReminderCard *snoozeArea = (ReminderCard *)[self card:snoozeControls]; snoozeArea.accent = YES;
        NSButton *snooze = [self button:@"再通知" selector:@selector(snoozeNotification:)]; snooze.toolTip = @"選んだ時間が過ぎたら、もう一度通知します";
        NSButton *close = [self button:@"閉じる" selector:@selector(closeNotification:)]; close.toolTip = @"この通知と、その再通知を終了します";
        NSStackView *footer = [NSStackView stackViewWithViews:@[snoozeArea, snooze, close]];
        footer.spacing = 12; footer.alignment = NSLayoutAttributeCenterY; [stack addArrangedSubview:footer];
    }
    self.reminderLabel.stringValue = [self reminderMessage];
    [self hideNotificationRecorder];
    [self.snoozeChoice selectItemAtIndex:0];
    [self.window makeFirstResponder:self.snoozeChoice];
    self.showingAlert = YES; [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    if (!self.testMode && !self.enabledTimer) self.enabledTimer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(checkEnabled:) userInfo:nil repeats:YES];
}
- (void)reminderTimerFired:(NSTimer *)timer { self.reminderTimer = nil; [self showNotification]; }
- (void)forwardNotification {
    NSString *bundle = NSBundle.mainBundle.bundlePath;
    for (NSUInteger i = 0; i < 4; i++) bundle = [bundle stringByDeletingLastPathComponent];
    if (![[NSBundle bundleWithPath:bundle].bundleIdentifier isEqualToString:@"com.outlook-attendance-reminder.app"]) { [NSApp terminate:nil]; return; }
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"outlook-attendance-reminder://remind/%@", self.kind]];
    NSWorkspaceOpenConfiguration *configuration = [NSWorkspaceOpenConfiguration configuration]; configuration.arguments = @[@"--reminder"];
    [[NSWorkspace sharedWorkspace] openURLs:@[url] withApplicationAtURL:[NSURL fileURLWithPath:bundle] configuration:configuration completionHandler:^(NSRunningApplication *application, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) {
                NSAlert *alert = [[NSAlert alloc] init]; alert.messageText = @"ときともを開けませんでした。";
                alert.informativeText = @"アプリケーションから「ときとも」を開き直してください。"; [alert runModal];
            }
            [NSApp terminate:nil];
        });
    }];
}
- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    if (self.notificationMode) return;
    for (NSURL *url in urls) {
        if (![url.scheme.lowercaseString isEqualToString:@"outlook-attendance-reminder"] || ![url.host isEqualToString:@"remind"] || url.query.length || url.fragment.length || url.user || url.password || url.port) continue;
        NSString *kind = [url.path isEqualToString:@"/start"] ? @"start" : ([url.path isEqualToString:@"/end"] ? @"end" : nil);
        if (!kind) continue;
        if (!self.window) { if (!self.pendingKinds) self.pendingKinds = [NSMutableArray array]; [self.pendingKinds addObject:kind]; }
        else [self presentReminderKind:kind test:NO];
    }
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)application hasVisibleWindows:(BOOL)visible {
    if (self.notificationMode) [self forwardNotification];
    else {
        [self.window makeKeyAndOrderFront:nil];
        [self refreshStatus];
        if ([[self recorderPreferences] boolForKey:@"openRequested"]) { [[self recorderPreferences] removeObjectForKey:@"openRequested"]; [self openRecorder:nil]; }
    }
    return YES;
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    NSString *identifier = NSBundle.mainBundle.bundleIdentifier;
    self.notificationMode = [identifier hasSuffix:@".start"] || [identifier hasSuffix:@".end"];
    if (self.notificationMode) {
        self.kind = [identifier hasSuffix:@".start"] ? @"start" : @"end";
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [self performSelector:@selector(forwardNotification) withObject:nil afterDelay:0];
    } else {
        UNUserNotificationCenter.currentNotificationCenter.delegate = self;
        self.launching = [NSProcessInfo.processInfo.arguments containsObject:@"--reminder"] || self.pendingKinds.count > 0;
        [self showManager];
        for (NSString *kind in self.pendingKinds) [self presentReminderKind:kind test:NO];
        self.pendingKinds = nil;
        if ([[self recorderPreferences] boolForKey:@"openRequested"]) { [[self recorderPreferences] removeObjectForKey:@"openRequested"]; [self openRecorder:nil]; }
    }
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    if (self.notificationMode) return NO;
    if (self.pomodoroRunning) return NO;
    for (ReminderController *notification in self.notifications.allValues) if (notification.reminderTimer || notification.showingAlert) return NO;
    return YES;
}
@end

@interface MeetingPanelController : ReminderController
@property NSDictionary *meetingInput;
@end

@implementation MeetingPanelController
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [self showMeetingPanel];
    NSBeep();
}
- (void)showMeetingPanel {
    NSScreen *screen = NSScreen.mainScreen;
    NSRect visible = screen.visibleFrame;
    CGFloat width = MIN(440, NSWidth(visible) - 32);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, width, 160)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    panel.hidesOnDeactivate = NO;
    self.window = panel;
    self.window.title = @"ときとも";
    self.window.releasedWhenClosed = NO;
    self.window.level = NSFloatingWindowLevel;
    self.window.collectionBehavior = NSWindowCollectionBehaviorMoveToActiveSpace | NSWindowCollectionBehaviorFullScreenAuxiliary;

    NSStackView *content = [self verticalStack:8];
    NSTextField *title = [self label:self.meetingInput[@"title"] size:18 strong:YES muted:NO];
    NSTextField *subject = [self label:self.meetingInput[@"subject"] size:15 strong:NO muted:NO];
    subject.maximumNumberOfLines = 6;
    subject.toolTip = subject.stringValue;
    [content addArrangedSubview:title];
    [content addArrangedSubview:subject];
    NSButton *confirm = [self button:@"確認" selector:@selector(confirmMeeting:)];
    confirm.keyEquivalent = @"\r";
    NSStackView *footer = [NSStackView stackViewWithViews:@[[NSView new], confirm]];
    footer.alignment = NSLayoutAttributeCenterY;
    [content addArrangedSubview:footer];
    for (NSView *view in content.arrangedSubviews) [view.widthAnchor constraintEqualToAnchor:content.widthAnchor].active = YES;

    ReminderCard *background = [ReminderCard new];
    background.canvas = YES;
    self.window.contentView = background;
    NSView *card = [self card:content];
    [background addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [card.leadingAnchor constraintEqualToAnchor:background.leadingAnchor constant:16],
        [card.trailingAnchor constraintEqualToAnchor:background.trailingAnchor constant:-16],
        [card.topAnchor constraintEqualToAnchor:background.topAnchor constant:16]
    ]];
    [background layoutSubtreeIfNeeded];
    [self.window setContentSize:NSMakeSize(width, ceil(content.fittingSize.height + 64))];
    NSRect frame = self.window.frame;
    [self.window setFrameOrigin:NSMakePoint(round(NSMidX(visible) - NSWidth(frame) / 2),
                                             round(NSMidY(visible) - NSHeight(frame) / 2))];
    [self.window makeFirstResponder:confirm];
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}
- (void)confirmMeeting:(id)sender { [self.window close]; }
@end

static ReminderController *reminderController;
int main(void) {
    @autoreleasepool {
        NSArray<NSString *> *arguments = NSProcessInfo.processInfo.arguments;
        if ([arguments containsObject:@"--check-meetings"]) {
            BOOL centered = [NSUserDefaults.standardUserDefaults boolForKey:MeetingCenterPreference];
            return CheckMeetingReminders(^BOOL(UNNotificationRequest *request) { return SendMeetingNotification(request, centered); });
        }
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.outlook-attendance-reminder.meeting"]) {
            NSDictionary *input = arguments.count >= 2 ? ReadMeetingPanelInput(arguments[1]) : nil;
            if (!input) return 1;
            NSApplication *application = [NSApplication sharedApplication];
            [application setActivationPolicy:NSApplicationActivationPolicyAccessory];
            MeetingPanelController *panel = [MeetingPanelController new];
            panel.meetingInput = input;
            reminderController = panel;
            application.delegate = panel;
            [application run];
            return 0;
        }
        NSApplication *application = [NSApplication sharedApplication];
        [application setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSString *name = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: @"ときとも";
        NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:name action:nil keyEquivalent:@""];
        NSMenu *sub = [[NSMenu alloc] initWithTitle:name];
        NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:[name stringByAppendingString:@"を終了"] action:@selector(terminate:) keyEquivalent:@"q"];
        quit.target = application; [sub addItem:quit]; item.submenu = sub; [menu addItem:item];
        NSMenuItem *editItem = [[NSMenuItem alloc] initWithTitle:@"編集" action:nil keyEquivalent:@""];
        NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"編集"];
        [editMenu addItem:[[NSMenuItem alloc] initWithTitle:@"切り取り" action:@selector(cut:) keyEquivalent:@"x"]];
        [editMenu addItem:[[NSMenuItem alloc] initWithTitle:@"コピー" action:@selector(copy:) keyEquivalent:@"c"]];
        [editMenu addItem:[[NSMenuItem alloc] initWithTitle:@"ペースト" action:@selector(paste:) keyEquivalent:@"v"]];
        [editMenu addItem:[[NSMenuItem alloc] initWithTitle:@"すべてを選択" action:@selector(selectAll:) keyEquivalent:@"a"]];
        editItem.submenu = editMenu; [menu addItem:editItem]; application.mainMenu = menu;
        reminderController = [[ReminderController alloc] init]; application.delegate = reminderController;
        [application run];
    }
    return 0;
}
