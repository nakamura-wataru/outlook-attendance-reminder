const { createHash } = require('node:crypto');
const ical = require('node-ical');

const outlookHosts = new Set(['outlook.office365.com', 'outlook.office.com', 'outlook.live.com']);
const maxBytes = 16 * 1024 * 1024;
const value = property => typeof property === 'string' ? property : property?.val || '';
const subjectKey = subject => subject.normalize('NFKC').trim().replace(/\s+/g, ' ').toLowerCase();
const addressOf = person => value(person).trim().replace(/^mailto:/i, '').toLowerCase();
const roomLabel = input => /会議室|Room(?![a-z])|(?:^|[^a-zA-Z]|[Cc]onference|[Mm]eeting|[Bb]oard|[Zz]oom)[Rr][Oo][Oo][Mm](?![a-z])/.test(String(input || '').normalize('NFKC').split('@')[0]);
class OutlookError extends Error {}

function connection(input) {
  let url;
  try { url = new URL(input.url.trim().replace(/^webcal:/i, 'https:')); } catch { /* Show a local error without the private URL. */ }
  if (url?.protocol !== 'https:' || !outlookHosts.has(url.hostname) || url.username || url.password || url.port || !/\.ics$/i.test(url.pathname)) {
    throw new OutlookError('Outlookの「予定表の公開」で発行したICSリンクを入力してください。');
  }
  const emails = String(input.email || '').toLowerCase().split(/[,、\s]+/).filter(Boolean);
  if (!emails.length || emails.some(email => !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)))
    throw new OutlookError('Outlookで使う自分のメールアドレスを入力してください。');
  return { url: url.href, email: emails.join(', ') };
}

// node-ical strips the X- prefix from Outlook's HTML and meeting URL fields.
const linkFields = ['url', 'conference', 'MICROSOFT-SKYPETEAMSMEETINGURL', 'description', 'ALT-DESC', 'location'];
const teamsJoinUrl = /^https:\/\/teams\.(?:microsoft|live)\.com(?::443)?\/(?:meet\/\d+|l\/meetup-join\/[a-z0-9%_:@.+-]+)(?=$|[/?#&)\].,;、。）」])/i;

function hasTeamsJoinLink(instance, series = instance) {
  return linkFields.some(field => {
    const property = instance[field] ?? series[field];
    if (!property) return false;
    return [].concat(property).some(entry => {
      const urls = value(entry).match(/https?:\/\/[^\s<>"']+/gi) || [];
      return urls.some(url => teamsJoinUrl.test(url));
    });
  });
}

function qualifies(instance, series, own, matchesSubject) {
  const attendee = instance.attendee ?? series.attendee;
  if (attendee == null) return matchesSubject || hasTeamsJoinLink(instance, series);
  const attendees = [].concat(attendee);
  if (!attendees.length) return false;
  const organizer = instance.organizer ?? series.organizer;
  const mine = person => own.has(addressOf(person));
  const declined = person => String(person?.params?.PARTSTAT || '').toUpperCase() === 'DECLINED';
  if (attendees.some(person => mine(person) && declined(person))) return false;
  if (!mine(organizer) && !attendees.some(mine)) return false;
  return [...attendees, organizer].some(person => {
    const address = addressOf(person), params = person?.params || {};
    return address && !mine(person) && !declined(person) &&
      !['RESOURCE', 'ROOM'].includes(String(params.CUTYPE).toUpperCase()) &&
      String(params.ROLE).toUpperCase() !== 'NON-PARTICIPANT' &&
      !roomLabel(params.CN) && !roomLabel(address);
  });
}

async function parseMeetings(body, email, from, to, subjectRules) {
  if (!/^BEGIN:VCALENDAR\s*$/mi.test(body)) throw new OutlookError('ICS予定表を読み取れません。HTMLリンクではなくICSリンクを指定してください。');
  const data = await ical.async.parseICS(body);
  const events = Object.values(data).filter(event => event?.type === 'VEVENT');
  const own = new Set(email.split(/[,、\s]+/));
  const keys = mode => Array.isArray(subjectRules?.[mode])
    ? subjectRules[mode].filter(rule => typeof rule === 'string').map(subjectKey).filter(Boolean) : [];
  const exact = new Set(keys('exact'));
  const contains = keys('contains');
  const targets = new Map();
  for (const event of events) {
    if (!event.uid || value(event.status).toUpperCase() === 'CANCELLED') continue;
    for (const item of ical.expandRecurringEvent(event, { from, to, expandOngoing: true })) {
      const instance = item.event;
      const subject = value(item.summary);
      const key = subjectKey(subject);
      const matchesSubject = exact.has(key) || contains.some(rule => key.includes(rule));
      if (item.isFullDay || item.end <= from || item.start > to || value(instance.status).toUpperCase() === 'CANCELLED' ||
          !qualifies(instance, event, own, matchesSubject)) continue;
      const id = createHash('sha256').update('outlook\n' + event.uid + '\n' + item.start.toISOString()).digest('hex');
      targets.set(id, { id, subject: subject || 'MTG', start: item.start.getTime() / 1000, end: item.end.getTime() / 1000 });
    }
  }
  const hasMeetingFields = targets.size > 0 || exact.size > 0 || contains.length > 0 || events.some(event =>
    [event, ...Object.values(event.recurrences || {})].some(item => item.attendee || hasTeamsJoinLink(item)));
  return { meetings: [...targets.values()].sort((a, b) => a.start - b.start),
    issue: events.length && !hasMeetingFields ? 'このICSには参加者情報もTeamsの参加リンクも見つかりませんでした。' : '' };
}

async function readOutlook(input, from, to, request = fetch) {
  const config = connection(input);
  try {
    const response = await request(config.url, { redirect: 'error', signal: AbortSignal.timeout(15000) });
    if (!response.ok || !response.body || Number(response.headers.get('content-length')) > maxBytes) throw new Error();
    const chunks = [];
    let size = 0;
    for await (const chunk of response.body) {
      size += chunk.length;
      if (size > maxBytes) throw new Error();
      chunks.push(chunk);
    }
    return await parseMeetings(Buffer.concat(chunks).toString('utf8'), config.email, from, to, input.subjectRules);
  } catch (error) {
    if (error instanceof OutlookError) throw error;
    throw new OutlookError('Outlook予定表を取得できませんでした。ICSリンクとネットワーク接続を確認してください。');
  }
}

module.exports = { connection, readOutlook, OutlookError };
