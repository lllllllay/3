'use strict';
'require view';

/* OpenClash 0.48 是 LuCI 老式 Lua 应用（lua controller + htm 模板），
   LibWrt 25.12 的 LuCI 26.x 已全面切到 ucode/JS，不认它的 menu.d 注册，
   所以「服务」里没有入口、直接访问 /admin/services/openclash 会 403。
   这里用原生 JS view 把 OpenClash 自带的 metacubexd 面板嵌进来。 */

return view.extend({
	render: function() {
		var host = window.location.hostname;

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, [ 'OpenClash' ]),
			E('div', { 'class': 'cbi-section' }, [
				E('p', {}, [
					'下面是 OpenClash 内核自带的控制面板（metacubexd）。首次打开要填密钥，',
					'在 ',
					E('code', {}, [ 'uci get openclash.config.secret' ]),
					' 里查。'
				]),
				E('p', {}, [
					'本站用的是 fake-ip + redirect，不要开 TUN；',
					':53 归 AdGuard Home，OpenClash 的 DNS 劫持必须保持关闭。'
				])
			]),
			E('iframe', {
				'src': 'http://' + host + ':9090/ui/',
				'style': 'width:100%;height:calc(100vh - 260px);min-height:600px;border:1px solid var(--border-color-medium,#ccc);border-radius:8px;'
			})
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
