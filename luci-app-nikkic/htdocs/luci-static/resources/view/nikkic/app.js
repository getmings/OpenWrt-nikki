'use strict';
'require form';
'require view';
'require uci';
'require poll';
'require tools.nikkic as nikkic';

function renderStatus(running) {
    return updateStatus(E('input', { id: 'core_status', style: 'border: unset; font-style: italic; font-weight: bold;', readonly: '' }), running);
}

function updateStatus(element, running) {
    if (element) {
        element.style.color = running ? 'green' : 'red';
        element.value = running ? _('Running') : _('Not Running');
    }
    return element;
}

return view.extend({
    load: function () {
        return Promise.all([
            uci.load('nikkic'),
            nikkic.version(),
            nikkic.status(),
            nikkic.listProfiles()
        ]);
    },
    render: function (data) {
        const subscriptions = uci.sections('nikkic', 'subscription');
        const appVersion = data[1].app ?? '';
        const coreVersion = data[1].core ?? '';
        const running = data[2];
        const profiles = data[3];

        let m, s, o;

        m = new form.Map('nikkic', _('Nikkic'), `${_('Transparent Proxy with Concord on OpenWrt.')} <a href="https://github.com/nikkinikki-org/OpenWrt-nikki/wiki" target="_blank">${_('How To Use')}</a>`);

        s = m.section(form.TableSection, 'status', _('Status'));
        s.anonymous = true;

        o = s.option(form.Value, '_app_version', _('App Version'));
        o.readonly = true;
        o.load = function () {
            return appVersion;
        };
        o.write = function () { };

        o = s.option(form.Value, '_core_version', _('Core Version'));
        o.readonly = true;
        o.load = function () {
            return coreVersion || _('Not installed');
        };
        o.write = function () { };

        o = s.option(form.DummyValue, '_core_status', _('Core Status'));
        o.cfgvalue = function () {
            return renderStatus(running);
        };
        poll.add(function () {
            return L.resolveDefault(nikkic.status()).then(function (running) {
                updateStatus(document.getElementById('core_status'), running);
            });
        });

        o = s.option(form.Button, 'reload');
        o.inputstyle = 'action';
        o.inputtitle = _('Reload Service');
        o.onclick = function () {
            return nikkic.reload();
        };

        o = s.option(form.Button, 'restart');
        o.inputstyle = 'negative';
        o.inputtitle = _('Restart Service');
        o.onclick = function () {
            return nikkic.restart();
        };

        o = s.option(form.Button, 'update_core');
        o.inputstyle = 'positive';
        o.inputtitle = _('Update Core');
        o.onclick = function () {
            return nikkic.updateCore();
        };

        o = s.option(form.Button, 'update_dashboard');
        o.inputstyle = 'positive';
        o.inputtitle = _('Update Dashboard');
        o.onclick = function () {
            return nikkic.updateDashboard();
        };

        o = s.option(form.Button, 'open_dashboard');
        o.inputtitle = _('Open Dashboard');
        o.onclick = function () {
            return nikkic.openDashboard();
        };

        s = m.section(form.NamedSection, 'config', 'config', _('App Config'));

        o = s.option(form.Flag, 'enabled', _('Enable'));
        o.rmempty = false;

        o = s.option(form.ListValue, 'profile', _('Choose Profile'));
        o.optional = true;

        for (const profile of profiles) {
            o.value('file:' + profile.name, _('File:') + profile.name);
        };

        for (const subscription of subscriptions) {
            o.value('subscription:' + subscription['.name'], _('Subscription:') + (subscription.name || subscription['.name']));
        };

        o = s.option(form.Value, 'start_delay', _('Start Delay'));
        o.datatype = 'uinteger';
        o.placeholder = _('Start Immidiately');

        o = s.option(form.Flag, 'scheduled_restart', _('Scheduled Restart'));
        o.rmempty = false;

        o = s.option(form.Value, 'scheduled_restart_cron', _('Scheduled Restart Cron'));
        o.retain = true;
        o.rmempty = false;
        o.depends('scheduled_restart', '1');

        o = s.option(form.Flag, 'test_profile', _('Test Profile'));
        o.rmempty = false;

        o = s.option(form.Flag, 'core_only', _('Core Only'));
        o.rmempty = false;

        o = s.option(form.Value, 'core_mirror', _('GitHub Accelerator Prefix'), _('Used for the accelerated choices in the address lists. Core version checks and downloads use it first, then GitHub.'));
        o.placeholder = 'https://example.com/';

        s = m.section(form.NamedSection, 'procd', 'procd', _('procd Config'));

        s.tab('general', _('General Config'));

        o = s.taboption('general', form.Flag, 'fast_reload', _('Fast Reload'));
        o.rmempty = false;

        o = s.taboption('general', form.ListValue, 'core_storage', _('Core Storage'), [
            _('Flash, uncompressed (recommended): the core runs from flash and uses the least memory.'),
            _('Flash, compressed: only a compressed copy is on flash and it is unpacked into memory at start. Saves flash, uses more memory.'),
            _('RAM, lost on reboot: the core is not written to flash and is downloaded again after a reboot, automatically when the plugin is enabled. Disabling and enabling the plugin needs no download.')
        ].join('<br />'));
        o.value('flash', _('Flash, uncompressed (recommended)'));
        o.value('compressed', _('Flash, compressed'));
        o.value('tmpfs', _('RAM (lost on reboot)'));
        o.default = 'flash';
        o.rmempty = false;

        o = s.taboption('general', form.Flag, 'release_core', _('Release Memory When Disabled'), _('Disabling the plugin removes the unpacked core from memory. It is unpacked again when the plugin is enabled. When off, the core stays in memory until reboot.'));
        o.rmempty = false;
        o.retain = true;
        o.depends('core_storage', 'compressed');

        o = s.taboption('general', form.Button, '_clear_core', _('Core in Memory'), _('Stop the plugin first. Afterwards the core is downloaded again at the next start.'));
        o.inputstyle = 'negative';
        o.inputtitle = _('Clear Core from Memory');
        o.depends('core_storage', 'tmpfs');
        o.onclick = function () {
            return nikkic.clearCore();
        };

        s.tab('rlimit', _('RLIMIT Config'));

        o = s.taboption('rlimit', form.Value, 'rlimit_nproc_soft', _('Number of Processes Soft Limit'));
        o.datatype = 'uinteger';

        o = s.taboption('rlimit', form.Value, 'rlimit_nproc_hard', _('Number of Processes Hard Limit'));
        o.datatype = 'uinteger';

        o = s.taboption('rlimit', form.Value, 'rlimit_address_space_soft', _('Address Space Size Soft Limit'));
        o.datatype = 'uinteger';
        o.placeholder = _('Unlimited');

        o = s.taboption('rlimit', form.Value, 'rlimit_address_space_hard', _('Address Space Size Hard Limit'));
        o.datatype = 'uinteger';
        o.placeholder = _('Unlimited');

        o = s.taboption('rlimit', form.Value, 'rlimit_data_soft', _('Heap Size Soft Limit'));
        o.datatype = 'uinteger';
        o.placeholder = _('Unlimited');

        o = s.taboption('rlimit', form.Value, 'rlimit_data_hard', _('Heap Size Hard Limit'));
        o.datatype = 'uinteger';
        o.placeholder = _('Unlimited');

        o = s.taboption('rlimit', form.Value, 'rlimit_stack_soft', _('Stack Size Soft Limit'));
        o.datatype = 'uinteger';
        o.placeholder = _('Unlimited');

        o = s.taboption('rlimit', form.Value, 'rlimit_stack_hard', _('Stack Size Hard Limit'));
        o.datatype = 'uinteger';
        o.placeholder = _('Unlimited');

        o = s.taboption('rlimit', form.Value, 'rlimit_nofile_soft', _('Number of Open Files Soft Limit'));
        o.datatype = 'uinteger';

        o = s.taboption('rlimit', form.Value, 'rlimit_nofile_hard', _('Number of Open Files Hard Limit'));
        o.datatype = 'uinteger';

        s.tab('performance', _('Performance Config'));

        o = s.taboption('performance', form.Value, 'env_tokio_worker_threads', _('Worker Threads'));
        o.datatype = 'and(uinteger,min(1))';
        o.placeholder = _('One per CPU core');

        o = s.taboption('performance', form.Value, 'memory_limit', _('Memory Limit (MiB)'), _('Connections are closed when the core runs short of memory'));
        o.datatype = 'and(uinteger,min(16))';
        o.placeholder = _('Unlimited');

        return m.render();
    }
});
