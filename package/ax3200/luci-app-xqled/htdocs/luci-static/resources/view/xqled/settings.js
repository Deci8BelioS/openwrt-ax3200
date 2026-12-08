'use strict';
'require view';
'require form';
'require rpc';
'require poll';
'require tools.widgets as widgets';

const getStatus = rpc.declare({ object: 'xqled', method: 'status', expect: { '': {} } });

const getService = rpc.declare({ object: 'xqled', method: 'service_status', expect: { '': {} } });
const serviceAction = rpc.declare({ object: 'xqled', method: 'service_action', params: ['action'], expect: { '': {} } });

const requestTest = rpc.declare({ object: 'xqled', method: 'test', params: ['mode'], expect: { '': {} } });

function stateText(state) {
	return ({
		disabled: _('Disabled'), inactive: _('Not running'), starting: _('Starting'),
		legacy: _('Legacy monitor detected; disable it first'), leds_off: _('LEDs disabled globally'),
		online: _('Internet reachable'), no_internet: _('WAN up, no Internet response'),
		discovery: _('Waiting for address or connection failed'), connecting: _('Connecting'),
		down: _('WAN down'),
		invalid: _('Invalid request'), unsupported: _('Unsupported device'),
		unavailable: _('Operation could not be completed')
	})[state] || _('Status unavailable');
}

return view.extend({
	render: function() {
		let m = new form.Map('xqled_monitor');
		let s = m.section(form.NamedSection, 'main', 'monitor', _('Monitor settings'));
		s.addremove = false;
		s.tab('settings', _('Service options'));
		s.tab('testing', _('Testing'));
		s.tab('information', _('Information'));
		let o = s.taboption('settings', form.Flag, 'enabled', _('Enable monitor'), _('Disable the legacy controller before enabling. When disabled, OpenWrt LED settings take over.'));
		o.rmempty = false; o.default = '0';
		o = s.taboption('settings', form.Flag, 'blue', _('Blue LED when online')); o.rmempty = false; o.default = '1';
		o = s.taboption('settings', widgets.NetworkSelect, 'wan', _('IPv4 WAN interface')); o.default = 'wan'; o.nocreate = true; o.rmempty = false;
		o = s.taboption('settings', form.Flag, 'ipv6', _('Check IPv6')); o.default = '1'; o.rmempty = false;
		o = s.taboption('settings', widgets.NetworkSelect, 'wan6', _('IPv6 WAN interface')); o.default = 'wan6'; o.nocreate = false; o.rmempty = false; o.retain = true; o.depends('ipv6', '1');
		for (const [name, title, min, max, def] of [
			['interval', _('Check interval (seconds)'), 5, 300, '15'],
			['timeout', _('Ping timeout (seconds)'), 1, 5, '2'],
			['failures', _('Consecutive failures before going purple'), 1, 5, '1']
		]) {
			o = s.taboption('settings', form.Value, name, title); o.datatype = `and(uinteger,range(${min},${max}))`; o.default = def; o.rmempty = false;
		}
		for (const [name, title, datatype, def] of [
			['target4a', _('Primary IPv4 probe'), 'ip4addr("nomask")', '1.1.1.1'],
			['target4b', _('Fallback IPv4 probe'), 'ip4addr("nomask")', '8.8.8.8'],
			['target6a', _('Primary IPv6 probe'), 'ip6addr("nomask")', '2606:4700:4700::1111'],
			['target6b', _('Fallback IPv6 probe'), 'ip6addr("nomask")', '2001:4860:4860::8888']
		]) {
			o = s.taboption('settings', form.Value, name, title); o.datatype = datatype; o.default = def; o.rmempty = false; o.retain = true;
			if (name.startsWith('target6')) o.depends('ipv6', '1');
		}
		const status = E('span', { 'role': 'status' }, [_('Status unavailable')]);
		const connection = E('span', { 'role': 'status' }, [_('Status unavailable')]);
		const ledDot = E('span', {
			'role': 'img', 'aria-label': _('LED status unavailable'), 'title': _('LED status unavailable'),
			'style': 'display:inline-block;width:0.65em;height:0.65em;border-radius:50%;box-sizing:border-box;border:1px solid currentColor;vertical-align:middle;flex:none'
		});
		const updateLedDot = data => {
			const active = ['online', 'no_internet', 'discovery', 'connecting', 'down'].includes(data.state);
			const mode = data.state === 'leds_off' ? 'off' : active ? data.led_mode : null;
			const modes = {
				blue: ['#4099f4', _('Solid blue')], yellow: ['#e7a52e', _('Solid amber')],
				purple: ['#ac73e6', _('Solid purple')], yellow_blink: ['#e7a52e', _('Blinking amber')],
				purple_blink: ['#ac73e6', _('Blinking purple')], off: ['transparent', _('Off')]
			};
			const item = Object.prototype.hasOwnProperty.call(modes, mode) ? modes[mode] : null;
			const label = item ? item[1] : _('LED status unavailable');
			ledDot.style.backgroundColor = item ? item[0] : 'transparent';
			ledDot.style.borderColor = item && item[0] !== 'transparent' ? item[0] : 'currentColor';
			ledDot.style.opacity = item ? '1' : '0.5';
			ledDot.setAttribute('title', label);
			ledDot.setAttribute('aria-label', label);
		};
		const boot = E('span', {}, [_('Status unavailable')]);
		const serviceResult = E('span', { 'role': 'status', 'style': 'margin-left: 0.5em' }, []);
		const serviceButtons = {};
		let service = {}, serviceBusy = false, serviceReady = false;
		const updateServiceButtons = () => {
			const allowed = serviceReady && !serviceBusy && !busy && L.hasViewPermission();
			for (const [action, button] of Object.entries(serviceButtons)) {
				const possible = ({start: service.configured === 1 && service.running === 0,
					restart: service.configured === 1 && service.running === 1,
					stop: service.running === 1, enable: service.autostart === 0,
					disable: service.autostart === 1})[action];
				button.disabled = !allowed || !possible;
			}
		};
		const sendService = action => {
			serviceBusy = true; updateServiceButtons(); updateButtons();
			return serviceAction(action).then(data => {
				if (!data.accepted) throw new Error(stateText(data.error));
				serviceResult.textContent = _('Service action completed');
			}).catch(e => {
				serviceResult.textContent = _('Service action failed') + ': ' + e.message;
			}).finally(() => { serviceBusy = false; return refresh(); });
		};
		for (const [action, label, style] of [
			['start', _('Start'), 'positive'], ['restart', _('Restart'), 'action'],
			['stop', _('Stop'), 'negative'], ['enable', _('Enable'), 'positive'],
			['disable', _('Disable'), 'negative']
		]) {
			serviceButtons[action] = E('button', { 'type': 'button',
				'class': 'btn cbi-button cbi-button-' + style, 'disabled': true,
				'click': () => sendService(action) }, [label]);
		}
		const row = (label, content, last) => E('div', { 'class': 'cbi-value' + (last ? ' cbi-value-last' : '') }, [
			E('div', { 'class': 'cbi-value-title' }, [label]),
			E('div', { 'class': 'cbi-value-field' }, content)
		]);
		const header = E('div', { 'class': 'cbi-section' }, [
			E('h2', {}, [_('Internet LED - Status')]),
			row(_('Service status'), [status]),
			row(_('Internet connection'), [E('span', { 'style': 'display:inline-flex;align-items:center;gap:0.45em' }, [ledDot, connection])]),
			row(_('Start on boot'), [boot]),
			row(_('Service control'), [E('div', { 'style': 'display:flex;flex-wrap:wrap;gap:0.35em;align-items:center' }, [
				serviceButtons.start, serviceButtons.restart, serviceButtons.stop,
				E('span', { 'style': 'width:1em' }), serviceButtons.enable, serviceButtons.disable, serviceResult
			]), E('div', { 'class': 'cbi-value-description' }, [_('Enable and Disable control startup at boot. Enable monitor in Service options to allow the service to run.')])], true)
		]);
		const testStatus = E('p', { 'role': 'status' }, [_('Automatic mode')]);
		const resultStatus = E('p', { 'role': 'status' }, []);
		const colors = {
			blue: _('Solid blue'), yellow: _('Solid amber'), purple: _('Solid purple'),
			yellow_blink: _('Blinking amber'), purple_blink: _('Blinking purple'), off: _('Off')
		};
		let available = false, busy = false;
		const buttons = [];
		const updateButtons = () => buttons.forEach(b => { b.disabled = busy || serviceBusy || !available; });
		const send = mode => {
			busy = true; updateButtons(); updateServiceButtons();
			return requestTest(mode).then(data => {
				if (!data.accepted) throw new Error(stateText(data.error));
				resultStatus.textContent = mode === 'auto' ? _('Automatic mode requested') : _('Test requested; wait for the monitor to apply it.');
			}).catch(e => {
				resultStatus.textContent = _('Unable to start LED test') + ': ' + e.message;
			}).finally(() => { busy = false; updateButtons(); updateServiceButtons(); return refresh(); });
		};
		for (const [mode, label] of Object.entries(colors).concat([['auto', _('Restore automatic mode')]])) {
			buttons.push(E('button', { 'type': 'button', 'class': 'btn cbi-button cbi-button-action', 'style': 'margin: 0.2em', 'disabled': true, 'click': () => send(mode) }, [label]));
		}
		const refresh = () => Promise.all([getStatus(), getService()]).then(([data, info]) => {
			service = info;
			serviceReady = typeof info.version === 'string' && [0, 1].includes(info.running) && [0, 1].includes(info.configured) && [0, 1].includes(info.autostart);
			status.textContent = serviceReady ? _('Version') + ' ' + info.version + ' - ' + (info.running ? _('Running') : _('Not running')) : _('Status unavailable');
			connection.textContent = stateText(data.state);
			updateLedDot(data);
			boot.textContent = serviceReady ? (info.autostart ? _('Enabled') : _('Disabled')) : _('Status unavailable');
			available = ['online', 'no_internet', 'discovery', 'connecting', 'down'].includes(data.state) && L.hasViewPermission();
			const mode = typeof data.test_mode === 'string' ? data.test_mode.replace(/^test_/, '') : '';
			testStatus.textContent = colors[mode] && data.test_remaining > 0 ? _('LED test active') + ': ' + colors[mode] + ' (' + data.test_remaining + ' s)' : _('Automatic mode');
			if (!available) testStatus.textContent = _('LED test requires an active monitor and enabled LEDs.');
			updateButtons(); updateServiceButtons();
		}).catch(() => {
			status.textContent = connection.textContent = boot.textContent = _('Status unavailable');
			updateLedDot({});
			available = false; serviceReady = false; updateButtons(); updateServiceButtons();
		});
		const tester = E('div', {}, [
			E('p', { 'class': 'cbi-section-descr' }, [_('Test each color for 10 seconds. Automatic mode resumes even if you close this page. Network connectivity and saved settings are not changed.')]),
			E('div', {}, buttons), testStatus, resultStatus
		]);
		o = s.taboption('testing', form.DummyValue, '_tester', _('LED tester'));
		o.renderWidget = () => tester;
		o.parse = () => Promise.resolve(); // Not a UCI option.
		const meanings = [
			['blue', '#4099f4', _('At least one configured IPv4 or IPv6 ICMP probe responded. The blue LED can be disabled in Service options.')],
			['purple', '#ac73e6', _('The WAN has a usable address, but the configured probes failed according to the failure threshold.')],
			['yellow', '#e7a52e', _('The WAN is starting a connection.')],
			['yellow_blink', '#e7a52e', _('Waiting for a usable WAN address or a connection attempt failed.')],
			['purple_blink', '#ac73e6', _('Available only in the LED tester; not an automatic connection state.')],
			['off', 'transparent', _('WAN disconnected, blue disabled while online, or LEDs globally disabled. Also available in the tester.')]
		];
		const legend = E('div', {}, [
			E('p', { 'class': 'cbi-section-descr' }, [_('Internet LED states on Xiaomi AX3200 / Redmi AX6S.')]),
			...meanings.map(([mode, color, description]) => E('div', { 'style': 'display:flex;align-items:flex-start;gap:0.6em;margin:0.8em 0' }, [
				E('span', { 'aria-hidden': 'true', 'style': 'display:inline-block;width:0.75em;height:0.75em;border-radius:50%;border:1px solid ' + (color === 'transparent' ? 'currentColor' : color) + ';background-color:' + color + ';flex:none;margin-top:0.3em;box-sizing:border-box' }),
				E('div', {}, [E('strong', {}, [colors[mode]]), E('div', {}, [description])])
			])),
			E('p', { 'class': 'cbi-section-descr' }, [_('ICMP probes do not verify DNS resolution or web access. When the monitor is disabled or stopped, native OpenWrt LED settings take over.')])
		]);
		o = s.taboption('information', form.DummyValue, '_information', _('LED states'));
		o.renderWidget = () => legend;
		o.parse = () => Promise.resolve(); // Read-only information, not a UCI option.
		poll.add(refresh, 2);
		return Promise.all([m.render(), refresh()]).then(result => E('div', {}, [header, result[0]]));
	}
});
