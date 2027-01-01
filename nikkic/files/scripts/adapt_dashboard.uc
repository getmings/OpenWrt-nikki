#!/usr/bin/ucode

// Adapts Zashboard to the original concord core. usage: ucode adapt_dashboard.uc <directory>
//
// The bundle is minified and its variable names change between releases, so every
// patch is found by a property name or string that stays, and names are captured.
// All patches must apply, otherwise nothing is written.

'use strict';

import { lsdir, readfile, writefile } from 'fs';

const ID = '([A-Za-z0-9_$]+)';

// literal text to find (exactly once), bytes to look around it, pattern, replacement
const patches = [
	// concord serves neither /upgrade nor /upgrade/ui nor /restart
	[ 'coreUpgrade:', 0, 200,
	  `coreUpgrade:${ID},coreRestart:${ID},dashboardUpgrade:${ID},`,
	  'coreUpgrade:!1,coreRestart:!1,dashboardUpgrade:!1,' ],
	// no /storage either
	[ ',independentLatency:', 60, 60, `syncSettings:${ID},independentLatency:`, 'syncSettings:!1,independentLatency:' ],
	[ 'coreUpdateCheck:', 0, 80, `coreUpdateCheck:${ID},configPatch:`, 'coreUpdateCheck:!1,configPatch:' ],
	// name the core
	[ 'fetchVersion:async()=>(await ', 0, 120,
	  'fetchVersion:async\\(\\)=>\\(await ' + ID + '\\(\\)\\)\\.data\\?\\.version\\|\\|``,',
	  'fetchVersion:async()=>{let v=(await $1()).data?.version;return v?`Concord `+v:``},' ],
	[ 'https://github.com/daeuniverse/dae`};default:return{logo:', 0, 200,
	  'default:return\\{logo:' + ID + ',url:' + ID + '\\[' + ID + '\\.value\\?\\.\\[0\\]\\?\\?' + ID + '\\.Meta\\]\\.url\\}',
	  'default:return{logo:$1,url:`https://github.com/concord-net/concord`}' ],
	// the settings that check for and install core upgrades
	[ 'P(e.$t(`settingsSectionCoreUpdates`))', 100, 50,
	  ID + '\\.value\\?\\(' + ID + '\\(\\),(' + ID + '\\(K,\\{key:3\\},)', '!1?($2(),$3' ],
	// never start a dashboard upgrade by itself
	[ 'repos/Zephyruso/zashboard/releases/latest', 0, 200,
	  `${ID}\\.value&&${ID}\\.value&&${ID}\\(\\)\\.catch`, '$1.value&&!1&&$3().catch' ],
	// only mixed-port can be changed while running
	[ 'max:`65535`,onChange:', 0, 80,
	  'max:`65535`,onChange:' + ID + '=>' + ID + '\\(' + ID + '\\.key,' + ID + '\\)',
	  'max:`65535`,disabled:$3.key!==`mixed-port`,onChange:$1=>$2($3.key,$4)' ],
];

function die_with(message) {
	warn(message, '\n');
	exit(1);
}

const dir = ARGV[0];
const html = readfile(`${dir}/index.html`);
if (html == null)
	die_with('No index.html.');

// other dashboards are left alone
if (index(lc(html), 'zashboard') < 0)
	exit(0);

let bundle;
for (let name in lsdir(`${dir}/assets`) ?? []) {
	if (match(name, /^index-[A-Za-z0-9_-]+\.js$/) && index(html, name) >= 0)
		bundle = name;
}
if (bundle == null)
	die_with('Cannot find the Zashboard bundle.');

let script = readfile(`${dir}/assets/${bundle}`);

for (let patch in patches) {
	const anchor = patch[0];
	const at = index(script, anchor);
	if (at < 0 || index(substr(script, at + length(anchor)), anchor) >= 0)
		die_with(`This Zashboard version is not supported (anchor: ${anchor}).`);
	const from = max(at - patch[1], 0);
	const to = min(at + patch[2], length(script));
	const window = substr(script, from, to - from);
	const pattern = regexp(patch[3]);
	if (!match(window, pattern))
		die_with(`This Zashboard version is not supported (pattern: ${anchor}).`);
	script = substr(script, 0, from) + replace(window, pattern, patch[4]) + substr(script, to);
}

if (writefile(`${dir}/assets/${bundle}`, script) == null)
	die_with('Cannot write the bundle.');

// the service worker must see that the file changed
const worker = readfile(`${dir}/sw.js`);
if (worker != null) {
	const old = `url:"assets/${bundle}",revision:null`;
	const at = index(worker, old);
	if (at >= 0)
		writefile(`${dir}/sw.js`, substr(worker, 0, at) + `url:"assets/${bundle}",revision:"concord-${time()}"` + substr(worker, at + length(old)));
}

writefile(`${dir}/.concord-adapted`, `${bundle}\n`);
