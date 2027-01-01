'use strict';
'require baseclass';
'require uci';
'require fs';
'require rpc';
'require request';
'require ui';

const callRCList = rpc.declare({
    object: 'rc',
    method: 'list',
    params: ['name'],
    expect: { '': {} }
});

const callRCInit = rpc.declare({
    object: 'rc',
    method: 'init',
    params: ['name', 'action'],
    expect: { '': {} }
});

const callFileWrite = rpc.declare({
    object: 'file',
    method: 'write',
    params: ['path', 'data', 'append', 'mode']
});

const callNikkicVersion = rpc.declare({
    object: 'luci.nikkic',
    method: 'version',
    expect: { '': {} }
});

const callNikkicProfile = rpc.declare({
    object: 'luci.nikkic',
    method: 'profile',
    params: ['defaults'],
    expect: { '': {} }
});

const callNikkicUpdateSubscription = rpc.declare({
    object: 'luci.nikkic',
    method: 'update_subscription',
    params: ['section_id'],
    expect: { '': {} }
});

const callNikkicAPI = rpc.declare({
    object: 'luci.nikkic',
    method: 'api',
    params: ['method', 'path', 'query', 'body'],
    expect: { '': {} }
});

const callNikkicRunTask = rpc.declare({
    object: 'luci.nikkic',
    method: 'run_task',
    params: ['task'],
    expect: { '': {} }
});

const callNikkicTaskStatus = rpc.declare({
    object: 'luci.nikkic',
    method: 'task_status',
    params: ['task'],
    expect: { '': {} }
});

const callNikkicUpdateProgress = rpc.declare({
    object: 'luci.nikkic',
    method: 'update_progress',
    expect: { '': {} }
});

const callNikkicGetIdentifiers = rpc.declare({
    object: 'luci.nikkic',
    method: 'get_identifiers',
    expect: { '': {} }
});

const callNikkicClearCore = rpc.declare({
    object: 'luci.nikkic',
    method: 'clear_core',
    expect: { '': {} }
});

const callNikkicDebug = rpc.declare({
    object: 'luci.nikkic',
    method: 'debug',
    expect: { '': {} }
});

const homeDir = '/etc/nikkic';
const profilesDir = `${homeDir}/profiles`;
const subscriptionsDir = `${homeDir}/subscriptions`;
const mixinFilePath = `${homeDir}/mixin.yaml`;
const runDir = `${homeDir}/run`;
const runProfilePath = `${runDir}/config.yaml`;
const providersDir = `${runDir}/providers`;
const ruleProvidersDir = `${providersDir}/rule`;
const proxyProvidersDir = `${providersDir}/proxy`;
const logDir = `/var/log/nikkic`;
const appLogPath = `${logDir}/app.log`;
const coreLogPath = `${logDir}/core.log`;
const debugLogPath = `${logDir}/debug.log`;
const nftDir = `${homeDir}/nftables`;

return baseclass.extend({
    homeDir: homeDir,
    profilesDir: profilesDir,
    subscriptionsDir: subscriptionsDir,
    mixinFilePath: mixinFilePath,
    runDir: runDir,
    runProfilePath: runProfilePath,
    ruleProvidersDir: ruleProvidersDir,
    proxyProvidersDir: proxyProvidersDir,
    appLogPath: appLogPath,
    coreLogPath: coreLogPath,
    debugLogPath: debugLogPath,

    status: async function () {
        return (await callRCList('nikkic'))?.nikkic?.running;
    },

    reload: function () {
        return callRCInit('nikkic', 'reload');
    },

    restart: function () {
        return callRCInit('nikkic', 'restart');
    },

    writefile: function (path, data, mode) {
        data = (data != null) ? String(data) : '';
        mode = (mode != null) ? mode : 0o644;

        const encoder = new TextEncoder();
        const decoder = new TextDecoder();
        const chunkSize = 8 * 1024;

        const bytes = encoder.encode(data);

        if (bytes.length <= chunkSize) {
            return callFileWrite(path, data, false, mode);
        }

        let promise = Promise.resolve();
        for(let offset = 0; offset < bytes.length; offset += chunkSize) {
            const chunkStart = offset;
            const chunkEnd = Math.min(offset + chunkSize, bytes.length);
            const isLastChunk = chunkEnd === bytes.length;
            const chunkBytes = bytes.slice(chunkStart, chunkEnd);
            const chunk = decoder.decode(chunkBytes, { stream: !isLastChunk });
            const append = offset > 0;
            promise = promise.then(() => callFileWrite(path, chunk, append, mode));
        }

        return promise;
    },

    version: function () {
        return callNikkicVersion();
    },

    profile: function (defaults) {
        return callNikkicProfile(defaults);
    },

    updateSubscription: function (section_id) {
        return callNikkicUpdateSubscription(section_id);
    },

    waitTask: async function (task, onTick) {
        const started = await callNikkicRunTask(task);
        let status = started?.success ? 'running' : 'failed';
        for (let i = 0; i < 450 && status === 'running'; i++) {
            await new Promise(function (resolve) { window.setTimeout(resolve, 2000); });
            if (onTick) {
                await onTick();
            }
            status = (await callNikkicTaskStatus(task))?.status ?? '';
        }
        return status;
    },

    notifyTask: function (status) {
        if (status === 'success') {
            ui.addNotification(null, E('p', _('Update successful.')), 'info');
        } else if (status.startsWith('latest ')) {
            ui.addNotification(null, E('p', `${_('Already the latest version:')} ${status.substring(7)}`), 'info');
        } else if (status === 'running') {
            ui.addNotification(null, E('p', _('Still running, check the app log.')), 'warning');
        } else {
            ui.addNotification(null, E('p', `${_('Update failed, check the app log.')} ${status}`), 'error');
        }
    },

    runTask: async function (task) {
        this.notifyTask(await this.waitTask(task));
    },

    updateDashboard: function () {
        return this.runTask('update_dashboard');
    },

    // a notification with a progress bar, the page stays usable underneath
    installCore: async function (task) {
        const text = E('p', _('Preparing the download…'));
        const fill = E('div', { style: 'width: 0%' });
        const bar = E('div', { class: 'cbi-progressbar', title: '' }, fill);
        const link = E('p', { style: 'word-break: break-all' });
        const box = ui.addNotification(_('Update Core'), [text, bar, link], 'info');

        const phases = {
            verify: _('Verifying…'),
            install: _('Installing, do not power off the router.'),
            compress: _('Compressing the core, this is slow on a router, do not power off.'),
            write: _('Writing to flash, do not power off the router.'),
            restart: _('Restarting the service…')
        };
        const mib = function (bytes) { return (bytes / 1048576).toFixed(1) + ' MiB'; };

        this.updating = true;
        try {
            const result = await this.waitTask(task, async function () {
                const p = await L.resolveDefault(callNikkicUpdateProgress(), {});
                if (!p.phase) {
                    return;
                }
                if (p.phase === 'download') {
                    const percent = p.total ? Math.min(100, Math.floor(p.done * 100 / p.total)) : null;
                    text.textContent = `${_('Downloading')} ${percent !== null ? percent + '%' : ''} (${mib(p.done)}${p.total ? ' / ' + mib(p.total) : ''})`;
                    fill.style.width = `${percent ?? 0}%`;
                    bar.setAttribute('title', percent !== null ? `${percent}%` : mib(p.done));
                } else {
                    text.textContent = phases[p.phase] ?? '';
                    fill.style.width = '100%';
                    bar.setAttribute('title', '100%');
                }
                if (p.url) {
                    const way = p.route === 'mirror' ? _('Downloading via GitHub accelerator')
                        : p.route === 'proxy' ? _('Downloading through the core proxy') : _('Direct download');
                    link.textContent = `${way} ${p.url}`;
                }
            });
            box?.remove();
            this.notifyTask(result);
            return result;
        } finally {
            this.updating = false;
        }
    },

    updateCore: async function () {
        if (this.updating) {
            return;
        }

        const status = await this.waitTask('check_core');
        const [state, latest, current] = status.split(' ');
        if (!['available', 'latest', 'broken', 'missing'].includes(state)) {
            this.notifyTask(status);
            return;
        }

        const install = async () => {
            ui.hideModal();
            const result = await this.installCore(state === 'latest' ? 'reinstall_core' : 'update_core');
            if (result === 'success') {
                window.setTimeout(function () { window.location.reload(); }, 5000);
            }
        };

        // nothing to lose without a core, download right away
        if (state === 'missing') {
            return install();
        }

        let title = _('New core version available');
        let lines = [`${_('Installed:')} ${current}`, `${_('Latest:')} ${latest}`];
        let action = _('Update');
        if (state === 'latest') {
            title = _('Update Core');
            lines = [`${_('Already the latest version:')} ${latest}`, _('Download and install it again?')];
        } else if (state === 'broken') {
            title = _('Update Core');
            lines = [_('The installed core is missing or damaged.'), `${_('Latest:')} ${latest}`];
            action = _('Continue');
        }

        ui.showModal(title, [
            ...lines.map(function (line) { return E('p', line); }),
            E('div', { class: 'right' }, [
                E('button', { class: 'btn', click: ui.hideModal }, _('Cancel')),
                ' ',
                E('button', { class: 'btn cbi-button-positive', click: install }, action)
            ])
        ]);
    },

    clearCore: async function () {
        const result = await callNikkicClearCore();
        if (result?.success) {
            ui.addNotification(null, E('p', _('The core was removed from memory.')), 'info');
        } else {
            ui.addNotification(null, E('p', result?.running ? _('Stop the plugin first.') : _('Cannot clear the core.')), 'warning');
        }
    },

    updateChinaIP: function () {
        return this.runTask('update_china_ip');
    },

    openDashboard: async function () {
        const profile = await callNikkicProfile({
            'external-ui-name': null,
            'external-controller': null,
            'secret': null
        });
        const uiName = profile['external-ui-name'];
        const apiListen = profile['external-controller'];
        const apiSecret = profile['secret'] ?? '';
        if (!apiListen) {
            return Promise.reject('API has not been configured');
        }

        const protocol = 'http';
        const port = apiListen.substring(apiListen.lastIndexOf(':') + 1);

        const params = {
            host: window.location.hostname,
            hostname: window.location.hostname,
            port: port,
            secret: apiSecret
        };
        const query = new URLSearchParams(params).toString();
        let url;
        if (uiName) {
            url = `${protocol}://${window.location.hostname}:${port}/ui/${uiName}/?${query}`;
        } else {
            url = `${protocol}://${window.location.hostname}:${port}/ui/?${query}`;
        }

        setTimeout(function () { window.open(url, '_blank') }, 0);

        return Promise.resolve();
    },

    getIdentifiers: function () {
        return callNikkicGetIdentifiers();
    },

    listProfiles: function () {
        return L.resolveDefault(fs.list(this.profilesDir), []);
    },

    listRuleProviders: function () {
        return L.resolveDefault(fs.list(this.ruleProvidersDir), []);
    },

    listProxyProviders: function () {
        return L.resolveDefault(fs.list(this.proxyProvidersDir), []);
    },

    getAppLog: function () {
        return L.resolveDefault(fs.read_direct(this.appLogPath));
    },

    getCoreLog: function () {
        return L.resolveDefault(fs.read_direct(this.coreLogPath));
    },

    clearAppLog: function () {
        return this.writefile(this.appLogPath, '');
    },

    clearCoreLog: function () {
        return this.writefile(this.coreLogPath, '');
    },

    debug: function () {
        return callNikkicDebug();
    },
})
