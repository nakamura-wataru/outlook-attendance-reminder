const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { spawnSync } = require('node:child_process');
const { readSchedule, validateSchedule, weeklyTargets } = require('./weekly-schedule.cjs');
const { nextReminder } = require('./calendar-core.cjs');
const label = 'com.outlook-attendance-reminder.calendar';
const meetingLabel = 'com.outlook-attendance-reminder.meetings';
class UiError extends Error {}
const xml = value => String(value).replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
const processDirectory = value => `(${[...new Set(['NFC', 'NFD'].map(form => value.normalize(form)))].map(entry => entry.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|')})`;

function makeAgent(bundle, root, arch, uid) {
  const runtime = path.join(bundle, 'Contents/Resources/runtime', arch, 'node');
  const worker = path.join(bundle, 'Contents/Resources/app/calendar-reminder.cjs');
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>${label}</string>
<key>ProgramArguments</key><array><string>${xml(runtime)}</string><string>${xml(worker)}</string></array>
<key>EnvironmentVariables</key><dict><key>ATTENDANCE_REMINDER_ROOT</key><string>${xml(root)}</string><key>ATTENDANCE_REMINDER_APP_PATH</key><string>${xml(bundle)}</string></dict>
<key>StartCalendarInterval</key><dict/>
<key>RunAtLoad</key><true/>
<key>LimitLoadToSessionType</key><string>Aqua</string>
<key>ProcessType</key><string>Background</string>
<key>StandardOutPath</key><string>${xml(path.join(root, 'calendar.log'))}</string>
<key>StandardErrorPath</key><string>${xml(path.join(root, 'calendar-error.log'))}</string>
</dict></plist>`;
}

function createManager(options = {}) {
  const home = options.home || os.homedir();
  const root = options.root || process.env.ATTENDANCE_REMINDER_ROOT || path.join(home, 'Library/Application Support/OutlookAttendanceReminder');
  const bundle = options.bundle || path.resolve(__dirname, '../../..');
  const arch = options.arch || process.arch;
  const domain = `gui/${options.uid ?? process.getuid()}`;
  const agents = path.join(home, 'Library/LaunchAgents'), agentPath = path.join(agents, `${label}.plist`);
  const meetingAgentPath = path.join(agents, `${meetingLabel}.plist`);
  const prefsPath = path.join(root, 'preferences.json'), schedulePath = path.join(root, 'schedule.json'), statePath = path.join(root, 'calendar-state.json');
  const outlookPath = path.join(root, 'outlook-meetings.json');
  const outlookSubjectPath = path.join(root, 'outlook-subject-rules.json');
  const legacyRoot = path.join(home, 'Library/Application Support/AttendanceReminder');
  const legacyConfig = path.join(home, '.outlook-calendar-sync/config.json');
  const call = options.call || ((command, args) => spawnSync(command, args, { encoding: 'utf8', timeout: 20000 }));
  const json = (file, fallback) => { try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return fallback; } };
  function ensureRoot() { fs.mkdirSync(root, { recursive: true, mode: 0o700 }); fs.chmodSync(root, 0o700); }
  function atomic(file, data) {
    ensureRoot();
    const temp = `${file}.${process.pid}.tmp`;
    try {
      fs.writeFileSync(temp, JSON.stringify(data), { mode: 0o600 });
      fs.renameSync(temp, file);
    } finally { fs.rmSync(temp, { force: true }); }
  }
  const loaded = () => call('/bin/launchctl', ['print', `${domain}/${label}`]).status === 0;
  const configured = () => { try { return fs.existsSync(schedulePath) && !!readSchedule(root); } catch { return false; } };
  const enabled = () => configured() && json(prefsPath, {}).enabled !== false && loaded();
  function requiredCall(command, args) {
    if (call(command, args).status !== 0) throw new UiError('通知の自動実行を設定できませんでした。Macにログインした状態で、もう一度お試しください。');
  }
  function retireLegacy() {
    if (!fs.existsSync(agents)) return;
    const programs = ['calendar-reminder.cjs', '出勤リマインダー.app', '退勤リマインダー.app'].map(file => path.join(legacyRoot, file));
    for (const entry of fs.readdirSync(agents)) {
      if (!entry.endsWith('.plist') || !entry.includes('attendance-reminder') || entry === `${label}.plist` || entry === `${meetingLabel}.plist`) continue;
      const result = call('/usr/bin/plutil', ['-convert', 'json', '-o', '-', path.join(agents, entry)]);
      if (result.status !== 0) continue;
      let old; try { old = JSON.parse(result.stdout); } catch { continue; }
      if (typeof old.Label !== 'string' || !Array.isArray(old.ProgramArguments) || !old.ProgramArguments.some(arg => programs.includes(arg))) continue;
      requiredCall('/bin/launchctl', ['disable', `${domain}/${old.Label}`]);
      if (call('/bin/launchctl', ['print', `${domain}/${old.Label}`]).status === 0) requiredCall('/bin/launchctl', ['bootout', `${domain}/${old.Label}`]);
    }
  }
  function cleanupOutlook() {
    const saved = json(schedulePath, null), state = json(statePath, {}) || {};
    const legacyOwned = fs.existsSync(path.join(legacyRoot, 'calendar-reminder.cjs'));
    const oldConfig = (legacyOwned ? json(legacyConfig, {}) : {}) || {};
    const files = ['config.json', 'config.json.tmp', 'calendar-state.json.tmp'];
    const needsCleanup = files.some(file => fs.existsSync(path.join(root, file))) || saved?.mode === 'outlook' || Array.isArray(state.targets) || Object.hasOwn(oldConfig, 'icsUrl');
    if (!needsCleanup) return;
    // Stop the previous worker before removing its link and downloaded data.
    if (loaded()) requiredCall('/bin/launchctl', ['bootout', `${domain}/${label}`]);
    retireLegacy();
    call('/usr/bin/pkill', ['-f', `^${processDirectory(legacyRoot)}/[^/]+[.]app/Contents/MacOS/(applet|launcher)( |$)`]);
    if (saved?.mode === 'outlook') {
      let weekly;
      try { weekly = validateSchedule({ ...saved, mode: 'weekly' }); }
      catch { fs.rmSync(schedulePath, { force: true }); weekly = null; }
      if (weekly) atomic(schedulePath, weekly);
    }
    if (fs.existsSync(statePath)) atomic(statePath, { notified: state.notified && typeof state.notified === 'object' && !Array.isArray(state.notified) ? state.notified : {} });
    for (const name of [...files, 'calendar-start.txt', 'calendar-end.txt', 'calendar-start.txt.tmp', 'calendar-end.txt.tmp', 'calendar.log', 'calendar-error.log']) fs.rmSync(path.join(root, name), { force: true });
    if (legacyOwned) {
      delete oldConfig.icsUrl;
      if (fs.existsSync(legacyConfig)) {
        if (Object.keys(oldConfig).length) { fs.writeFileSync(legacyConfig, JSON.stringify(oldConfig), { mode: 0o600 }); fs.chmodSync(legacyConfig, 0o600); }
        else fs.rmSync(legacyConfig);
      }
      fs.rmSync(`${legacyConfig}.tmp`, { force: true });
      for (const name of ['config.json', 'config.json.tmp', 'calendar-state.json', 'calendar-state.json.tmp', 'calendar-start.txt', 'calendar-end.txt', 'calendar.log', 'calendar-error.log']) fs.rmSync(path.join(legacyRoot, name), { force: true });
    }
  }
  function registerAgent(file, name, plist) {
    fs.mkdirSync(agents, { recursive: true, mode: 0o700 });
    const service = `${domain}/${name}`;
    const previous = fs.existsSync(file) ? fs.readFileSync(file) : null;
    const wasLoaded = call('/bin/launchctl', ['print', service]).status === 0;
    if (name === meetingLabel && wasLoaded && previous?.toString() === plist) return;
    const temp = `${file}.${process.pid}.tmp`;
    try {
      fs.writeFileSync(temp, plist, { mode: 0o600 });
      requiredCall('/usr/bin/plutil', ['-lint', temp]);
      if (wasLoaded) requiredCall('/bin/launchctl', ['bootout', service]);
      fs.renameSync(temp, file);
      try {
        requiredCall('/bin/launchctl', ['enable', service]);
        requiredCall('/bin/launchctl', ['bootstrap', domain, file]);
      } catch (error) {
        if (previous) fs.writeFileSync(file, previous, { mode: 0o600 }); else fs.rmSync(file, { force: true });
        if (wasLoaded && previous) call('/bin/launchctl', ['bootstrap', domain, file]);
        throw error;
      }
    } finally { fs.rmSync(temp, { force: true }); }
  }
  function startMeetings() {
    const launcher = path.join(bundle, 'Contents/MacOS/launcher');
    const plist = `<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>Label</key><string>${meetingLabel}</string>
<key>ProgramArguments</key><array><string>${xml(launcher)}</string><string>--check-meetings</string>${fs.existsSync(outlookPath) ? '<string>--outlook-ics</string>' : ''}</array>
<key>AssociatedBundleIdentifiers</key><array><string>com.outlook-attendance-reminder.app</string></array>
<key>StartCalendarInterval</key><dict/>
<key>RunAtLoad</key><true/>
<key>LimitLoadToSessionType</key><string>Aqua</string>
</dict></plist>`;
    registerAgent(meetingAgentPath, meetingLabel, plist);
  }
  function activateMeetingSource(config) {
    const previous = json(outlookPath, null);
    if (config) atomic(outlookPath, config); else fs.rmSync(outlookPath, { force: true });
    try { startMeetings(); } catch (error) {
      if (previous) atomic(outlookPath, previous); else fs.rmSync(outlookPath, { force: true });
      throw error;
    }
  }
  async function connectOutlook(file) {
    let input;
    try { input = JSON.parse(fs.readFileSync(file, 'utf8')); }
    catch { throw new UiError('Outlookの接続設定を読み取れませんでした。'); }
    finally { if (file) fs.rmSync(file, { force: true }); }
    const { connection, readOutlook } = require('./outlook-meetings.cjs');
    const config = connection({ url: input.url || json(outlookPath, {}).url, email: input.email });
    const now = new Date();
    const { issue } = await readOutlook({ ...config, subjectRules: outlookSubjectRules() }, now, new Date(now.getTime() + 8 * 86400000), options.fetch);
    activateMeetingSource(config);
    return issue;
  }
  async function outlookTargets(seconds) {
    if (![300, 8 * 86400].includes(seconds)) throw new UiError('予定の取得期間が正しくありません。');
    const now = options.now ? options.now() : new Date();
    const config = { ...json(outlookPath, {}), subjectRules: outlookSubjectRules() };
    return require('./outlook-meetings.cjs').readOutlook(config, now, new Date(now.getTime() + seconds * 1000), options.fetch);
  }
  function outlookSubjectRules() {
    return json(outlookSubjectPath, { exact: [], contains: [] });
  }
  function saveOutlookSubjectRules(file) {
    let input;
    try { input = JSON.parse(fs.readFileSync(file, 'utf8')); }
    catch { throw new UiError('件名の設定を読み取れませんでした。'); }
    finally { if (file) fs.rmSync(file, { force: true }); }
    if (typeof input?.exact !== 'string' || typeof input?.contains !== 'string') {
      throw new UiError('件名は1行に1件ずつ入力してください。');
    }
    const lines = value => [...new Set(value.split(/\r\n?|\n/).map(line => line.trim()).filter(Boolean))];
    atomic(outlookSubjectPath, { exact: lines(input.exact), contains: lines(input.contains) });
  }
  function stopMeetings() {
    const service = `${domain}/${meetingLabel}`;
    if (call('/bin/launchctl', ['print', service]).status === 0) requiredCall('/bin/launchctl', ['bootout', service]);
    fs.rmSync(meetingAgentPath, { force: true });
  }
  function start() {
    cleanupOutlook();
    if (!configured()) throw new UiError('先に月〜金の出勤・退勤時刻を設定してください。');
    if (!['arm64', 'x64'].includes(arch)) throw new UiError('このMacの種類には対応していません。');
    ensureRoot(); fs.mkdirSync(agents, { recursive: true, mode: 0o700 });
    for (const filename of ['calendar.log', 'calendar-error.log']) {
      const file = path.join(root, filename); fs.closeSync(fs.openSync(file, 'a', 0o600)); fs.chmodSync(file, 0o600);
    }
    registerAgent(agentPath, label, makeAgent(bundle, root, arch, options.uid ?? process.getuid()));
    atomic(prefsPath, { enabled: true }); retireLegacy();
    return '通知を開始しました。アプリを閉じても通知は続きます。';
  }
  function stop() {
    requiredCall('/bin/launchctl', ['disable', `${domain}/${label}`]);
    if (loaded()) requiredCall('/bin/launchctl', ['bootout', `${domain}/${label}`]);
    const reminders = processDirectory(path.join(bundle, 'Contents/Resources/reminders'));
    call('/usr/bin/pkill', ['-f', `^${reminders}/[^/]+[.]app/Contents/MacOS/(applet|launcher)( |$)`]);
    atomic(prefsPath, { enabled: false }); retireLegacy();
    return '通知を停止しました。再開するまで通知しません。';
  }
  function configureSchedule(inputFile) {
    let value;
    try { value = JSON.parse(fs.readFileSync(inputFile, 'utf8')); }
    catch { throw new UiError('週間予定を読み取れませんでした。もう一度設定してください。'); }
    finally { if (inputFile) fs.rmSync(inputFile, { force: true }); }
    let schedule; try { schedule = validateSchedule(value); } catch (error) { throw new UiError(error.message); }
    cleanupOutlook();
    const previous = fs.existsSync(schedulePath) ? fs.readFileSync(schedulePath) : null;
    atomic(schedulePath, schedule);
    try { start(); } catch (error) {
      if (previous) atomic(schedulePath, JSON.parse(previous)); else fs.rmSync(schedulePath, { force: true });
      throw error;
    }
    return '月〜金の週間予定で通知を開始しました。出勤は5分前、退勤は予定時刻にお知らせします。';
  }
  function ensure() {
    if (fs.existsSync(meetingAgentPath)) startMeetings();
    cleanupOutlook();
    if (!configured() || json(prefsPath, {}).enabled === false) return;
    const wanted = makeAgent(bundle, root, arch, options.uid ?? process.getuid());
    if (!loaded() || !fs.existsSync(agentPath) || fs.readFileSync(agentPath, 'utf8') !== wanted) start();
  }
  function status() {
    if (!configured()) return '週間予定：未設定\n月〜金の出勤・退勤時刻を設定してください。';
    return enabled() ? '通知：有効\n通知元：週間予定（月〜金）\n出勤は5分前、退勤は予定時刻にお知らせします。' : '通知：停止中\n「通知を再開」から再開できます。';
  }
  function overview() {
    const now = options.now ? options.now() : new Date(), ready = configured(), active = enabled();
    const notified = json(statePath, {}).notified || {};
    const outlookEmail = json(outlookPath, {}).email || '';
    return { outlookEmail, configured: ready, enabled: active, meetingsEnabled: fs.existsSync(meetingAgentPath), source: 'weekly', nextReminder: active ? nextReminder(weeklyTargets(readSchedule(root), now), notified, now) : null };
  }
  return { root, bundle, configured, enabled, start, stop, startMeetings, stopMeetings, activateMeetingSource, connectOutlook, outlookTargets, outlookSubjectRules, saveOutlookSubjectRules, configureSchedule, schedule: () => readSchedule(root), cleanupOutlook, ensure, status, overview };
}
module.exports = { createManager, makeAgent, UiError };
if (require.main === module) {
  (async () => {
    const manager = createManager(), command = process.argv[2];
    if (command === 'configured') console.log(manager.configured() ? 'yes' : 'no');
    else if (command === 'enabled') console.log(manager.enabled() ? 'yes' : 'no');
    else if (['status', 'start', 'stop', 'ensure'].includes(command)) { const result = manager[command](); if (result) console.log(result); }
    else if (command === 'start-meetings') manager.activateMeetingSource(null);
    else if (command === 'connect-outlook') { const issue = await manager.connectOutlook(process.argv[3]); if (issue) console.log(issue); }
    else if (command === 'outlook-targets') console.log(JSON.stringify(await manager.outlookTargets(Number(process.argv[3]))));
    else if (command === 'outlook-subject-rules') console.log(JSON.stringify(manager.outlookSubjectRules()));
    else if (command === 'save-outlook-subject-rules') manager.saveOutlookSubjectRules(process.argv[3]);
    else if (command === 'stop-meetings') manager.stopMeetings();
    else if (command === 'schedule') console.log(JSON.stringify(manager.schedule()));
    else if (command === 'overview' || command === 'overview-refresh') console.log(JSON.stringify(manager.overview()));
    else if (command === 'configure-schedule') console.log(manager.configureSchedule(process.argv[3]));
    else throw new UiError('この操作には対応していません。');
  })().catch(error => {
    const known = error instanceof UiError || error instanceof require('./outlook-meetings.cjs').OutlookError;
    console.error(known ? error.message : '設定を変更できませんでした。もう一度お試しください。');
    process.exitCode = 1;
  });
}
