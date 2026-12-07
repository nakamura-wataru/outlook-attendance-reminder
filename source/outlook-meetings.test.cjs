const test = require('node:test');
const assert = require('node:assert/strict');
const { connection, readOutlook } = require('./outlook-meetings.cjs');
const config = { url: 'https://outlook.office365.com/owa/calendar/fixture/calendar.ics', email: 'me@example.com, alias@example.com' };
const from = new Date('2026-11-27T00:55:00Z'), to = new Date('2026-11-27T01:00:00Z');
const event = (uid, lines) => ['BEGIN:VEVENT', 'UID:' + uid, 'DTSTART:20261127T010000Z', 'DTEND:20261127T013000Z', 'SUMMARY:' + uid, ...lines, 'END:VEVENT'].join('\r\n');
const body = entries => ['BEGIN:VCALENDAR', 'VERSION:2.0', ...entries, 'END:VCALENDAR'].join('\r\n');
const fetchFeed = async entries => readOutlook(config, from, to, () => new Response(body(entries)));
const self = 'ATTENDEE:mailto:ME@example.com', host = 'ORGANIZER:mailto:me@example.com', person = 'ATTENDEE;CN=Brook:mailto:brook@room.example';
test('OutlookのICSで本人・会議室・設備を除き、招待された1対1も通知する', async () => {
  const room = 'ATTENDEE;CN="東京 会議室":mailto:tokyo@example.com';
  const entries = [
    event('solo', [host, self]), event('alias', [host, 'ATTENDEE:mailto:alias@example.com']),
    event('room', [host, room]), event('named-room', [host, 'ATTENDEE;CN=TokyoRoomA:mailto:res1@example.com']), event('resource', [host, 'ATTENDEE;CUTYPE=RESOURCE:mailto:one@example.com']),
    event('room-mailbox', [host, 'ATTENDEE:mailto:Room01@example.com']),
    event('hosted', [host, person, room]), event('invitation', ['ORGANIZER:mailto:tom@example.com', self]),
    event('declined', ['ORGANIZER:mailto:tom@example.com', 'ATTENDEE;PARTSTAT=DECLINED:mailto:me@example.com']),
    event('unrelated', ['ORGANIZER:mailto:other@example.com', person]),
    event('cancelled', [host, person, 'STATUS:CANCELLED'])
  ];
  const result = await fetchFeed(entries);
  assert.deepEqual(result.meetings.map(item => item.subject).sort(), ['hosted', 'invitation']);
  assert.equal(result.issue, '');
});
test('参加者を省略したICSでは件名や主催者だけでMTGと判定しない', async () => {
  const result = await fetchFeed([event('MTG', ['ORGANIZER:mailto:someone@example.com'])]);
  assert.deepEqual(result.meetings, []);
  assert.match(result.issue, /参加者情報/);
});
const teams = 'https://teams.microsoft.com/meet/1234567890123?p=fixture';
test('ICSの出席者欄がない予定だけTeams参加リンクで補う', async () => {
  const link = 'DESCRIPTION:Microsoft Teams 会議\\n参加する: ' + teams;
  const result = await fetchFeed([
    event('fallback', [link]),
    event('html', ['X-ALT-DESC;FMTTYPE=text/html:<a href="https://teams.microsoft.com/l/meetup-join/19%3ameeting_fixture%40thread.v2/0">参加</a>']),
    event('metadata', ['X-MICROSOFT-SKYPETEAMSMEETINGURL:' + teams]),
    event('location', ['LOCATION:https://teams.live.com/meet/1234567890123']),
    event('other person', [host, person]),
    event('self only', [host, self, link]),
    event('room only', [host, 'ATTENDEE;CUTYPE=ROOM:mailto:resource@example.com', link]),
    event('declined', ['ORGANIZER:mailto:other@example.com', 'ATTENDEE;PARTSTAT=DECLINED:mailto:me@example.com', link]),
    event('cancelled', [link, 'STATUS:CANCELLED']),
    event('all day', [link]).replace('DTSTART:20261127T010000Z', 'DTSTART;VALUE=DATE:20261127').replace('DTEND:20261127T013000Z', 'DTEND;VALUE=DATE:20261128'),
    event('meeting options', ['URL:https://teams.microsoft.com/meetingOptions/?fixture']),
    event('lookalike', ['DESCRIPTION:https://teams.microsoft.com.example.invalid/meet/123456']),
    event('other site', ['DESCRIPTION:https://example.invalid/?next=' + teams]),
    event('name only', ['DESCRIPTION:Microsoft Teams 会議']),
    event('empty join link', ['URL:https://teams.microsoft.com/l/meetup-join/'])
  ]);
  assert.deepEqual(result.meetings.map(x => x.subject).sort(), ['fallback', 'html', 'location', 'metadata', 'other person']);
  assert.equal(result.issue, '');
  assert.ok(!JSON.stringify(result).includes('p=fixture'));
});

test('出席者欄がない定例では例外回の本文と出席者を優先する', async () => {
  const series = event('weekly-link', ['RRULE:FREQ=WEEKLY;COUNT=3', 'DESCRIPTION:' + teams]).replaceAll('20261127', '20261113');
  const read = lines => fetchFeed([series, event('weekly-link', ['RECURRENCE-ID:20261127T010000Z', ...lines])]);
  assert.equal((await read(['LOCATION:会議室'])).meetings.length, 1);
  assert.equal((await read(['DESCRIPTION:対面のみ'])).meetings.length, 0);
  assert.equal((await read([host, self])).meetings.length, 0);
  assert.equal((await read(['STATUS:CANCELLED'])).meetings.length, 0);
});

test('出席者欄がないICSでもTeamsリンクがあれば、通知対象のない時間帯は正常な空結果になる', async () => {
  const later = event('later', ['DESCRIPTION:' + teams]).replaceAll('20261127', '20261128');
  assert.deepEqual(await fetchFeed([later]), { meetings: [], issue: '' });
});
test('定例の開始変更を変更後の時刻で拾い、削除・古い時刻では通知しない', async () => {
  const series = event('weekly', [host, person, 'RRULE:FREQ=WEEKLY;COUNT=3', 'EXDATE:20261120T010000Z']).replaceAll('20261127', '20261113');
  const moved = event('weekly', ['RECURRENCE-ID:20261127T010000Z']).replace('DTSTART:20261127T010000Z','DTSTART:20261127T030000Z').replace('DTEND:20261127T013000Z', 'DTEND:20261127T033000Z');
  const request = () => new Response(body([series, moved]));
  assert.equal((await readOutlook(config, from, to, request)).meetings.length, 0);
  assert.equal((await readOutlook(config, new Date('2026-11-27T02:55Z'), new Date('2026-11-27T03:00Z'), request)).meetings.length, 1);
  assert.equal((await readOutlook(config, new Date('2026-11-20T00:55Z'), new Date('2026-11-20T01:00Z'), request)).meetings.length, 0);
});
test('復帰時は開催中の単発・定例・時間変更した回を終了直前まで取得する', async () => {
  const entries = [
    event('single', ['DESCRIPTION:' + teams]),
    event('weekly', [host, person, 'RRULE:FREQ=WEEKLY;COUNT=3']).replaceAll('20261127', '20261113'),
    event('moved', [host, person, 'RRULE:FREQ=WEEKLY;COUNT=3']).replaceAll('20261127', '20261113'),
    event('moved', ['RECURRENCE-ID:20261127T010000Z']).replace('DTSTART:20261127T010000Z', 'DTSTART:20261127T010500Z')
  ];
  const at = async time => {
    const start = new Date('2026-11-27T' + time + 'Z');
    return (await readOutlook(config, start, new Date(+start + 300000), () => new Response(body(entries)))).meetings;
  };
  const before = await at('00:55:00');
  const onTime = await at('01:00:00');
  assert.deepEqual(onTime.filter(x => x.subject !== 'moved'), before);
  const ongoing = await at('01:29:59');
  assert.deepEqual(ongoing, onTime);
  assert.deepEqual(ongoing.map(x => x.subject).sort(), ['moved', 'single', 'weekly']);
  assert.ok(ongoing.every(x => x.end === Date.parse('2026-11-27T01:30:00Z') / 1000));
  assert.deepEqual(await at('01:30:00'), []);
});
test('OutlookのHTTPS・webcalリンクを受け付け、未知のURLやHTMLは取得しない', async () => {
  assert.equal(connection({ ...config, url: config.url.replace('https:', 'webcal:') }).url, config.url);
  for (const url of ['https://outlook.office.com.example.invalid/a.ics', 'https://outlook.office.com/a.html', 'http://outlook.office.com/a.ics']) {
    await assert.rejects(readOutlook({ ...config, url }, from, to, () => assert.fail()), /ICSリンク/);
  }
  await assert.rejects(readOutlook(config, from, to, () => new Response('<html>sign in</html>')), /ICS予定表/);
});

test('全文一致と含むは出席者欄がない予定だけに適用し、変更回の実際の件名を使う', async () => {
  const recurring = event('series', ['RRULE:FREQ=WEEKLY;COUNT=3']).replaceAll('20261127', '20261113');
  const requested = event('team', []).replace('SUMMARY:team', 'SUMMARY:チーム長定例');
  const related = event('team-prep', []).replace('SUMMARY:team-prep', 'SUMMARY:チーム長定例の準備');
  const oneOnOne = event('series', ['RECURRENCE-ID:20261127T010000Z']).replace('SUMMARY:series', 'SUMMARY:架空の １ＯＮ１');
  const entries = [
    requested, related, recurring, oneOnOne, event('1on1 個人予定', [host, self]),
    event('1on1 会議室のみ', [host, 'ATTENDEE;CUTYPE=ROOM:mailto:room@example.com']),
    event('1on1 辞退', ['ORGANIZER:mailto:other@example.com', 'ATTENDEE;PARTSTAT=DECLINED:mailto:me@example.com']),
    event('1on1 キャンセル', ['STATUS:CANCELLED']), event('他の予定', [])
  ];
  const subjectRules = { exact: ['チーム長定例'], contains: ['', ' 1on1 ', '   '] };
  const result = await readOutlook({ ...config, subjectRules }, from, to, () => new Response(body(entries)));
  assert.deepEqual(result.meetings.map(item => item.subject).sort(), ['チーム長定例', '架空の １ＯＮ１'].sort());
  assert.equal(result.issue, '');
});
