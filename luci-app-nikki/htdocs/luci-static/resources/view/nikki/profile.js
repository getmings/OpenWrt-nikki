'use strict';
'require form';
'require view';
'require uci';
'require ui';
'require tools.nikki as nikki';

const ICONS = {
    update: 'M21 12a9 9 0 1 1-2.6-6.4M21 3v6h-6',
    edit: 'M12 20h9M16.5 3.5a2.1 2.1 0 0 1 3 3L7 19l-4 1 1-4z',
    delete: 'M3 6h18M8 6V4h8v2M6 6l1 14h10l1-14M10 11v5M14 11v5',
    add: 'M12 5v14M5 12h14'
};

const CSS = `
.nikki-subs { display: grid; grid-template-columns: repeat(auto-fill, minmax(230px, 1fr)); gap: 14px; padding: 4px 0; }
.nikki-sub { display: flex; flex-direction: column; justify-content: space-between; gap: 10px; min-width: 0; min-height: 168px; padding: 14px 15px; box-sizing: border-box; border: 1px solid rgba(128,128,128,.3); border-radius: 14px; }
.nikki-sub-top { display: flex; align-items: center; justify-content: space-between; gap: 6px; }
.nikki-sub-name { font-size: 15px; font-weight: 600; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.nikki-sub-actions { display: flex; flex-shrink: 0; gap: 2px; }
.nikki-subs button.nikki-icon { display: inline-flex; align-items: center; justify-content: center; width: 28px; height: 28px; min-width: 0; margin: 0; padding: 0; border: 0; border-radius: 7px; background: transparent; box-shadow: none; color: inherit; cursor: pointer; }
.nikki-subs button.nikki-icon:hover { background: rgba(128,128,128,.18); }
.nikki-subs button.nikki-icon:disabled { opacity: .4; cursor: wait; }
.nikki-subs button.nikki-icon.is-danger:hover { color: #d9363e; }
.nikki-muted { font-size: 12px; opacity: .7; }
.nikki-err { color: #d9363e; opacity: 1; }
.nikki-meta { display: flex; justify-content: space-between; gap: 6px; font-size: 12px; margin: 4px 0; }
.nikki-bar { height: 5px; border-radius: 3px; background: rgba(128,128,128,.25); overflow: hidden; }
.nikki-bar > div { height: 100%; background: #3b82f6; }
.nikki-bar > div.is-low { background: #e6a23c; }
.nikki-bar > div.is-empty { background: #d9363e; }
.nikki-subs button.nikki-add { display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 8px; width: 100%; height: auto; min-height: 168px; margin: 0; border: 1.5px dashed rgba(128,128,128,.5); border-radius: 14px; background: transparent; box-shadow: none; color: inherit; cursor: pointer; }
.nikki-confirm { border-color: #d9363e; }
.nikki-confirm-actions { display: flex; gap: 8px; justify-content: flex-end; }
`;

function icon(name) {
    const ns = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(ns, 'svg');
    const path = document.createElementNS(ns, 'path');
    const attrs = { viewBox: '0 0 24 24', width: 16, height: 16, fill: 'none', stroke: 'currentColor', 'stroke-width': 2, 'stroke-linecap': 'round', 'stroke-linejoin': 'round' };
    for (const key in attrs) {
        svg.setAttribute(key, attrs[key]);
    }
    path.setAttribute('d', ICONS[name]);
    svg.appendChild(path);
    return svg;
}

function iconButton(name, title, click, extraClass, disabled) {
    const button = E('button', {
        'type': 'button',
        'class': `nikki-icon ${extraClass || ''}`,
        'title': title,
        'aria-label': title,
        'click': click
    }, [icon(name)]);
    button.disabled = !!disabled;
    return button;
}

// parses the strings written by format_filesize, e.g. "12.5 GB"
function parseSize(value) {
    const match = String(value || '').match(/^([\d.e+]+)\s*([KMGTP]?)B$/);
    return match ? Number(match[1]) * Math.pow(1024, ['', 'K', 'M', 'G', 'T', 'P'].indexOf(match[2])) : null;
}

function formatSize(bytes) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
    let i = 0;
    while (bytes >= 1024 && i < units.length - 1) {
        bytes /= 1024;
        i++;
    }
    return `${Number(bytes.toFixed(2))} ${units[i]}`;
}

function subscriptionHeaders(section_id) {
    return uci.sections('nikki', 'subscription_header').filter((header) => header.subscription === section_id);
}

function reloadConfig() {
    uci.unload('nikki');
    return uci.load('nikki');
}

// the update script reads the committed config, so changes have to be applied at once
async function commit() {
    await uci.save();
    if (Object.keys(await uci.changes()).length > 0) {
        await uci.callApply(10, false);
        await ui.changes.init();
    }
    await reloadConfig();
}

function notifyError(message) {
    ui.addNotification(null, E('p', message), 'error');
}

return view.extend({
    load: function () {
        return Promise.all([
            uci.load('nikki')
        ]);
    },
    render: function (data) {
        let m, s, o;

        m = new form.Map('nikki');

        s = m.section(form.NamedSection, 'config', 'config', _('Profile'));

        o = s.option(form.FileUpload, '_upload_profile', _('Upload Profile'));
        o.browser = true;
        o.enable_download = true;
        o.root_directory = nikki.profilesDir;
        o.write = function (section_id, formvalue) {
            return true;
        };

        const grid = E('div', { 'class': 'nikki-subs' });
        const busy = {};
        const stats = {};
        let confirming = null;

        const loadStats = async function (section_id) {
            stats[section_id] = await L.resolveDefault(nikki.subscriptionStats(section_id), {});
            renderCards();
        };

        const update = async function (section_id) {
            if (busy[section_id]) {
                return;
            }
            busy[section_id] = true;
            renderCards();
            try {
                const result = await nikki.updateSubscription(section_id);
                await reloadConfig();
                // the script exits 0 even if the download fails, check the flag it wrote
                if (!result?.success || uci.get('nikki', section_id, 'success') === '0') {
                    notifyError(_('Update failed, check the app log.'));
                }
            } catch (e) {
                notifyError(`${_('Update failed, check the app log.')} ${e.message || e}`);
            }
            delete busy[section_id];
            await loadStats(section_id);
        };

        const remove = async function (section_id) {
            confirming = null;
            try {
                for (const header of subscriptionHeaders(section_id)) {
                    uci.remove('nikki', header['.name']);
                }
                uci.remove('nikki', section_id);
                if (uci.get('nikki', 'config', 'profile') === `subscription:${section_id}`) {
                    uci.unset('nikki', 'config', 'profile');
                }
                await commit();
            } catch (e) {
                notifyError(e.message || String(e));
                await reloadConfig();
            }
            renderCards();
        };

        const openEditor = async function (section_id) {
            const isNew = section_id == null;
            if (isNew) {
                section_id = uci.add('nikki', 'subscription', `sub_${Date.now().toString(36)}`);
            }

            const map = new form.Map('nikki');
            // keep header add/remove local until the dialog is saved, so cancel can discard it
            map.save = function (cb) {
                return this.parse().then(cb).then(() => this.load()).then(() => this.renderContents());
            };

            const section = map.section(form.NamedSection, section_id, 'subscription');
            let o, so;

            o = section.option(form.Value, 'name', _('Subscription Name'));
            o.rmempty = false;
            if (!isNew) {
                o.default = section_id;
            }

            o = section.option(form.Value, 'url', _('Subscription Url'));
            o.rmempty = false;

            o = section.option(form.Value, 'info_url', _('Subscription Info Url'));

            o = section.option(form.Value, 'user_agent', _('User Agent'));
            o.default = 'clash';
            o.rmempty = false;
            o.value('clash');
            o.value('clash.meta');
            o.value('mihomo');

            o = section.option(form.ListValue, 'prefer', _('Prefer'));
            o.default = 'remote';
            o.rmempty = false;
            o.value('remote', _('Remote'));
            o.value('local', _('Local'));

            o = section.option(form.SectionValue, '_headers', form.TableSection, 'subscription_header', _('Headers'));
            o.subsection.addremove = true;
            o.subsection.anonymous = true;
            o.subsection.sortable = true;
            o.subsection.filter = function (header_section) {
                const subscription = uci.get('nikki', header_section, 'subscription');
                return !subscription || subscription === section_id;
            };
            o.parse = function () {
                for (const header_section of this.subsection.cfgsections()) {
                    uci.set('nikki', header_section, 'subscription', section_id);
                }
                return this.subsection.parse();
            };

            so = o.subsection.option(form.Value, 'name', _('Header Name'));
            so.rmempty = false;

            so = o.subsection.option(form.Value, 'value', _('Header Value'));
            so.rmempty = false;

            so = o.subsection.option(form.Flag, 'for_info', _('Use for Subscription Info'));
            so.default = '1';
            so.rmempty = false;

            so = o.subsection.option(form.Flag, 'for_content', _('Use for Subscription Content'));
            so.default = '1';
            so.rmempty = false;

            const node = await map.render();

            const cancel = async function () {
                await reloadConfig();
                ui.hideModal();
                renderCards();
            };

            const save = async function () {
                try {
                    await map.save();
                } catch (e) {
                    // invalid fields are highlighted by the form
                    return;
                }
                try {
                    await commit();
                } catch (e) {
                    notifyError(e.message || String(e));
                    return;
                }
                ui.hideModal();
                renderCards();
                if (isNew) {
                    await update(section_id);
                }
            };

            ui.showModal(isNew ? _('Add Subscription') : _('Edit Subscription'), [
                node,
                E('div', { 'class': 'right' }, [
                    E('button', { 'type': 'button', 'class': 'btn cbi-button', 'click': cancel }, _('Cancel')),
                    ' ',
                    E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-positive', 'click': ui.createHandlerFn(this, save) }, _('Save'))
                ])
            ], 'cbi-modal');
        };

        const renderCard = function (sub) {
            const section_id = sub['.name'];
            const name = sub.name || section_id;

            if (confirming === section_id) {
                return E('div', { 'class': 'nikki-sub nikki-confirm' }, [
                    E('div', { 'class': 'nikki-sub-name' }, `${_('Delete')} "${name}"?`),
                    E('div', { 'class': 'nikki-confirm-actions' }, [
                        E('button', { 'type': 'button', 'class': 'btn cbi-button', 'click': () => { confirming = null; renderCards(); } }, _('Cancel')),
                        E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-negative', 'click': () => remove(section_id) }, _('Delete'))
                    ])
                ]);
            }

            const used = parseSize(sub.used);
            const total = parseSize(sub.total);
            const remaining = total > 0 ? Math.max(0, total - (used || 0)) : null;
            const percent = total > 0 ? Math.min(100, remaining / total * 100) : 0;
            const failed = sub.success === '0';

            let status = sub.update ? `${_('Update At')} ${sub.update}` : _('Not updated yet');
            if (busy[section_id]) {
                status = _('Updating...');
            } else if (failed) {
                status = _('Update failed, check the app log.');
            }

            const traffic = [];
            if (total > 0) {
                traffic.push(
                    E('div', { 'class': 'nikki-meta' }, [
                        E('span', {}, `${_('Remaining')} ${formatSize(remaining)}`),
                        E('span', {}, formatSize(total))
                    ]),
                    E('div', { 'class': 'nikki-bar' }, [
                        E('div', { 'class': percent < 10 ? 'is-empty' : percent < 25 ? 'is-low' : '', 'style': `width:${percent.toFixed(1)}%` })
                    ])
                );
            } else if (used != null) {
                traffic.push(E('div', { 'class': 'nikki-meta' }, `${_('Used')} ${formatSize(used)}`));
            }

            return E('div', { 'class': 'nikki-sub' }, [
                E('div', {}, [
                    E('div', { 'class': 'nikki-sub-top' }, [
                        E('span', { 'class': 'nikki-sub-name', 'title': name }, name),
                        E('div', { 'class': 'nikki-sub-actions' }, [
                            iconButton('update', _('Update'), () => update(section_id), '', busy[section_id]),
                            iconButton('edit', _('Edit'), () => openEditor(section_id), '', busy[section_id]),
                            iconButton('delete', _('Delete'), () => { confirming = section_id; renderCards(); }, 'is-danger', busy[section_id])
                        ])
                    ]),
                    E('div', { 'class': `nikki-muted ${failed && !busy[section_id] ? 'nikki-err' : ''}` }, status)
                ]),
                E('div', {}, [
                    E('div', { 'class': 'nikki-muted' }, `${_('Expire At')} ${sub.expire ? sub.expire.split(' ')[0] : '—'}`),
                    E('div', {}, traffic),
                    E('div', { 'class': 'nikki-muted', 'style': 'margin-top:7px' },
                        `${stats[section_id]?.nodes ?? '—'} ${_('Nodes')} · ${stats[section_id]?.rulesets ?? '—'} ${_('Rule Sets')}`)
                ])
            ]);
        };

        const renderCards = function () {
            grid.replaceChildren(
                ...uci.sections('nikki', 'subscription').map(renderCard),
                E('button', { 'type': 'button', 'class': 'nikki-add', 'click': () => openEditor(null) }, [icon('add'), E('span', {}, _('Add Subscription'))])
            );
        };

        renderCards();
        for (const sub of uci.sections('nikki', 'subscription')) {
            loadStats(sub['.name']);
        }

        return m.render().then((node) => E([], [
            E('style', {}, CSS),
            node,
            E('div', { 'class': 'cbi-section' }, [
                E('h3', {}, _('Subscription')),
                grid
            ])
        ]));
    }
});
