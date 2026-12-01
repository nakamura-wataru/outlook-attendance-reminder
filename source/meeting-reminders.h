#import <EventKit/EventKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <UserNotifications/UserNotifications.h>
#import <CommonCrypto/CommonDigest.h>

static const NSTimeInterval MeetingLeadTime = 5 * 60;

static BOOL MeetingCalendarAllowed(void) {
    EKAuthorizationStatus status = [EKEventStore authorizationStatusForEntityType:EKEntityTypeEvent];
    if (@available(macOS 14, *)) return status == EKAuthorizationStatusFullAccess;
    return status == EKAuthorizationStatusAuthorized;
}

static void RequestMeetingCalendar(EKEventStore *store, EKEventStoreRequestAccessCompletionHandler handler) {
    if (@available(macOS 14, *)) [store requestFullAccessToEventsWithCompletion:handler];
    else [store requestAccessToEntityType:EKEntityTypeEvent completion:handler];
}

static BOOL MeetingRoomName(NSString *value) {
    if (!value.length) return NO;
    NSString *name = [value precomposedStringWithCompatibilityMapping];
    // Inspect the mailbox name only. A person's email domain can also contain "room".
    name = [name componentsSeparatedByString:@"@"].firstObject;
    static NSRegularExpression *rooms;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        rooms = [NSRegularExpression regularExpressionWithPattern:
            @"会議室|Room(?![a-z])|(?<![a-zA-Z])(?i:room)(?![a-z])|(?i:conference|meeting|board|zoom)(?i:room)(?![a-z])"
            options:0 error:nil];
    });
    return [rooms firstMatchInString:name options:0 range:NSMakeRange(0, name.length)] != nil;
}

static BOOL OtherMeetingParticipant(EKParticipant *person) {
    if (!person || person.isCurrentUser || person.participantStatus == EKParticipantStatusDeclined ||
        person.participantRole == EKParticipantRoleNonParticipant ||
        person.participantType == EKParticipantTypeRoom || person.participantType == EKParticipantTypeResource) return NO;
    NSString *address = person.URL.resourceSpecifier.stringByRemovingPercentEncoding;
    return (person.name.length || address.length) && !MeetingRoomName(person.name) && !MeetingRoomName(address);
}

static BOOL IsMeeting(EKEvent *event) {
    if (event.allDay || event.status == EKEventStatusCanceled || !event.attendees.count) return NO;
    // Some accounts mark only the invitee or only the organizer as currentUser.
    NSArray<EKParticipant *> *people = event.organizer ? [event.attendees arrayByAddingObject:event.organizer] : event.attendees;
    NSMutableSet<NSString *> *ownAddresses = [NSMutableSet set];
    BOOL includesMe = NO;
    for (EKParticipant *person in people) {
        if (!person.isCurrentUser) continue;
        if (person.participantStatus == EKParticipantStatusDeclined) return NO;
        includesMe = YES;
        NSString *address = person.URL.absoluteString.stringByRemovingPercentEncoding.lowercaseString;
        if (address.length) [ownAddresses addObject:address];
    }
    if (!includesMe) return NO;
    for (EKParticipant *person in people) {
        NSString *address = person.URL.absoluteString.stringByRemovingPercentEncoding.lowercaseString;
        if (address.length && [ownAddresses containsObject:address]) continue;
        if (OtherMeetingParticipant(person)) return YES;
    }
    return NO;
}

static NSString *MeetingOccurrenceKey(EKEvent *event) {
    NSString *identifier = event.calendarItemExternalIdentifier;
    if (!identifier.length) identifier = event.eventIdentifier;
    if (!identifier.length) return nil;
    NSString *occurrence = [NSString stringWithFormat:@"%@\n%.3f", identifier, event.startDate.timeIntervalSince1970];
    NSData *data = [occurrence dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    return [[NSData dataWithBytes:digest length:sizeof(digest)] base64EncodedStringWithOptions:0];
}

static NSArray<NSDictionary *> *MeetingsInWindow(EKEventStore *store, NSDate *now, NSTimeInterval horizon, NSDictionary *notified) {
    NSDate *last = [now dateByAddingTimeInterval:horizon];
    NSArray *calendars = [[store calendarsForEntityType:EKEntityTypeEvent] filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"type == %d", EKCalendarTypeExchange]];
    if (!calendars.count) return @[];
    NSPredicate *range = [store predicateForEventsWithStartDate:now endDate:last calendars:calendars];
    NSMutableArray *meetings = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet setWithArray:notified.allKeys];
    NSArray *events = [[store eventsMatchingPredicate:range] sortedArrayUsingSelector:@selector(compareStartDateWithEvent:)];
    for (EKEvent *event in events) {
        NSDate *end = event.endDate ?: event.startDate;
        if ([end compare:now] != NSOrderedDescending || [event.startDate compare:last] == NSOrderedDescending || !IsMeeting(event)) continue;
        NSString *key = MeetingOccurrenceKey(event);
        if (!key || [seen containsObject:key]) continue;
        [seen addObject:key];
        [meetings addObject:@{@"id": key, @"subject": event.title.length ? event.title : @"MTG",
                             @"start": event.startDate, @"end": end, @"due": [event.startDate dateByAddingTimeInterval:-MeetingLeadTime]}];
    }
    return meetings;
}

// Read only the filtered result from the bundled ICS client. The subscription URL stays in its private settings file.
static NSArray<NSDictionary *> *OutlookLinkMeetings(NSTimeInterval horizon, NSDictionary *history, NSString **issue) {
    NSString *runner = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"launch-manager.sh"];
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/bin/bash"];
    task.arguments = @[runner, @"outlook-targets", [@(horizon) stringValue]];
    NSPipe *output = [NSPipe pipe];
    task.standardOutput = output;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    NSData *data = nil;
    if ([task launchAndReturnError:nil]) {
        data = [output.fileHandleForReading readDataToEndOfFile];
        [task waitUntilExit];
    }
    NSDictionary *result = data && task.terminationStatus == 0 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![result[@"meetings"] isKindOfClass:NSArray.class]) {
        *issue = @"Outlook予定表を取得できません。ICSリンクとネットワーク接続を確認してください。";
        return @[];
    }
    if ([result[@"issue"] length]) *issue = result[@"issue"];
    NSMutableArray *meetings = [NSMutableArray array];
    for (NSDictionary *item in result[@"meetings"]) {
        if (history[item[@"id"]]) continue;
        NSDate *start = [NSDate dateWithTimeIntervalSince1970:[item[@"start"] doubleValue]];
        NSDate *end = [NSDate dateWithTimeIntervalSince1970:[(item[@"end"] ?: item[@"start"]) doubleValue]];
        [meetings addObject:@{@"id": item[@"id"], @"subject": item[@"subject"], @"start": start, @"end": end,
                             @"due": [start dateByAddingTimeInterval:-MeetingLeadTime]}];
    }
    return meetings;
}

static BOOL MeetingDisplayAwake(void) {
    // A dark wake can run the LaunchAgent while all displays are still asleep.
    CGDirectDisplayID displays[32];
    uint32_t count = 0;
    if (CGGetActiveDisplayList(32, displays, &count) != kCGErrorSuccess) return NO;
    for (uint32_t i = 0; i < count; i++) if (!CGDisplayIsAsleep(displays[i])) return YES;
    return NO;
}

static NSString *const MeetingHistory = @"notifiedMeetingOccurrences";
static int DeliverMeetingReminders(NSArray *meetings, NSDate *now, NSUserDefaults *defaults, BOOL displayAwake,
                                  BOOL (^send)(UNNotificationRequest *)) {
    if (!displayAwake) return 0;
    NSMutableDictionary *history = [[defaults dictionaryForKey:MeetingHistory] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSUInteger previousCount = history.count;
    NSSet *current = [NSSet setWithArray:[meetings valueForKey:@"id"]];
    for (NSString *key in history.allKeys) {
        if ([history[key] doubleValue] < now.timeIntervalSince1970 - 86400 && ![current containsObject:key]) [history removeObjectForKey:key];
    }
    if (history.count != previousCount) [defaults setObject:history forKey:MeetingHistory];
    NSDateFormatter *time = [NSDateFormatter new];
    time.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Tokyo"];
    time.dateFormat = @"H:mm";
    int result = 0;
    for (NSDictionary *meeting in meetings) {
        NSTimeInterval untilStart = [meeting[@"start"] timeIntervalSinceDate:now];
        if (history[meeting[@"id"]] || untilStart > MeetingLeadTime || [meeting[@"end"] timeIntervalSinceDate:now] <= 0) continue;
        UNMutableNotificationContent *content = [UNMutableNotificationContent new];
        content.title = [NSString stringWithFormat:@"MTGのお知らせ · %@開始", [time stringFromDate:meeting[@"start"]]];
        content.body = meeting[@"subject"];
        content.sound = UNNotificationSound.defaultSound;
        UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:meeting[@"id"] content:content trigger:nil];
        if (!send(request)) { result = 1; continue; }
        history[meeting[@"id"]] = @([meeting[@"end"] timeIntervalSince1970]);
        [defaults setObject:history forKey:MeetingHistory];
    }
    return result;
}

static int CheckMeetingReminders(void) {
    NSArray *meetings;
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--outlook-ics"]) {
        NSString *issue = nil;
        meetings = OutlookLinkMeetings(MeetingLeadTime, @{}, &issue);
        if (issue) return 1;
    } else {
        if (!MeetingCalendarAllowed()) return 1;
        meetings = MeetingsInWindow([EKEventStore new], NSDate.date, MeetingLeadTime, @{});
    }
    return DeliverMeetingReminders(meetings, NSDate.date, NSUserDefaults.standardUserDefaults, MeetingDisplayAwake(), ^BOOL(UNNotificationRequest *request) {
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        __block BOOL accepted = NO;
        [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request withCompletionHandler:^(NSError *error) {
            accepted = error == nil;
            dispatch_semaphore_signal(done);
        }];
        return dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC)) == 0 && accepted;
    });
}
