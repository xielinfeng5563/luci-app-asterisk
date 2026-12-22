/* luci-app-asterisk frontend */
(function () {
	"use strict";

	var root = document.getElementById("ast-app");
	if (!root) return;

	var API = root.getAttribute("data-api");
	var SETTINGS = root.getAttribute("data-settings");
	var content = document.getElementById("ast-content");
	var alertBox = document.getElementById("ast-alert");
	var connBadge = document.getElementById("ast-conn");
	var subtitle = document.getElementById("ast-subtitle");
	var toastEl = document.getElementById("ast-toast");
	var modal = document.getElementById("ast-modal");
	var modalTitle = document.getElementById("ast-modal-title");
	var modalBody = document.getElementById("ast-modal-body");
	var modalFoot = document.getElementById("ast-modal-foot");

	var state = {
		tab: "status",
		auto: true,
		timer: null,
		toastTimer: null,
		stack: "pjsip",
		cdrFilter: { extension: "", date: "", disposition: "", keyword: "", limit: "100" }
	};

	function esc(v) {
		return String(v === undefined || v === null ? "" : v)
			.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
			.replace(/"/g, "&quot;").replace(/'/g, "&#39;");
	}

	function toast(msg, kind) {
		toastEl.textContent = msg;
		toastEl.className = "ast-toast " + (kind || "");
		toastEl.hidden = false;
		clearTimeout(state.toastTimer);
		state.toastTimer = setTimeout(function () { toastEl.hidden = true; }, 4000);
	}

	function showAlert(msg) {
		alertBox.textContent = msg;
		alertBox.hidden = false;
	}

	function clearAlert() {
		alertBox.textContent = "";
		alertBox.hidden = true;
	}

	function updateConn(err) {
		if (err) {
			connBadge.className = "ast-conn bad";
			connBadge.textContent = "AMI 未连接";
		} else {
			connBadge.className = "ast-conn ok";
			connBadge.textContent = "AMI 已连接";
		}
	}

	function request(op, params, cb, silent) {
		var body = [];
		body.push("op=" + encodeURIComponent(op));
		Object.keys(params || {}).forEach(function (k) {
			body.push(encodeURIComponent(k) + "=" + encodeURIComponent(params[k] === undefined ? "" : params[k]));
		});
		fetch(API, {
			method: "POST",
			credentials: "same-origin",
			headers: { "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8" },
			body: body.join("&")
		}).then(function (r) {
			return r.json();
		}).then(function (d) {
			if (!d || typeof d !== "object") throw new Error("invalid JSON response");
			if (d.error) {
				if (!silent) toast(d.error, "bad");
				if (op === "status") updateConn(d.error);
			} else if (!d.ok && !silent) {
				toast("操作失败", "bad");
			}
			if (cb) cb(d);
		}).catch(function (e) {
			if (!silent) toast("请求失败: " + e.message, "bad");
			if (cb) cb({ ok: false, error: e.message });
		});
	}

	function fmtDur(sec) {
		var s = Math.max(0, parseInt(sec, 10) || 0);
		var h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60;
		function pad(n) { return n < 10 ? "0" + n : String(n); }
		return h > 0 ? h + ":" + pad(m) + ":" + pad(r) : pad(m) + ":" + pad(r);
	}

	function badge(text, cls) {
		return '<span class="ast-badge ' + (cls || "") + '">' + esc(text) + "</span>";
	}

	function stateBadge(s) {
		var t = String(s || "").toLowerCase();
		if (t === "up" || t === "connected" || t === "active" || t === "通话中")
			return badge(s || "通话中", "ok");
		if (t === "ringing" || t === "ring" || t === "振铃")
			return badge("振铃", "warn");
		if (t === "dialing" || t === "dial" || t === "拨号中")
			return badge("拨号中", "info");
		if (t === "hold" || t === "保持")
			return badge("保持", "warn");
		return badge(s || "空闲", "");
	}

	function peerBadge(p) {
		if (!p) return badge("未知", "");
		if (p.online) return badge("在线", "ok");
		return badge("离线", "bad");
	}

	function dispBadge(d) {
		if (d === "ANSWERED") return badge("已接通", "ok");
		if (d === "BUSY") return badge("忙", "warn");
		if (d === "FAILED") return badge("失败", "bad");
		if (d === "NO ANSWER") return badge("未接", "");
		return badge(d || "-", "");
	}

	function loading() {
		return '<div class="ast-loading">正在加载…</div>';
	}

	function showModal(title, bodyHtml, buttons) {
		modalTitle.textContent = title;
		modalBody.innerHTML = bodyHtml;
		modalFoot.innerHTML = "";
		(buttons || []).forEach(function (b) {
			var el = document.createElement("button");
			el.type = "button";
			el.className = b.cls || "ast-btn";
			el.textContent = b.label;
			el.addEventListener("click", function () {
				if (b.action) b.action();
				if (b.close) closeModal();
			});
			modalFoot.appendChild(el);
		});
		modal.hidden = false;
	}

	function closeModal() {
		modal.hidden = true;
		modalBody.innerHTML = "";
		modalFoot.innerHTML = "";
	}

	modal.addEventListener("click", function (e) {
		if (e.target && e.target.getAttribute("data-close") === "1") closeModal();
	});
	document.addEventListener("keydown", function (e) {
		if (e.key === "Escape" && !modal.hidden) closeModal();
	});

	function openActionModal(title, fields, values, submitFn) {
		values = values || {};
		var html = '<form id="ast-form" novalidate><div class="ast-form-grid">';
		fields.forEach(function (f) {
			var v = values[f.name] !== undefined && values[f.name] !== null
				? values[f.name]
				: (f.default !== undefined ? f.default : "");
			var cls = f.full ? " ast-field ast-full" : " ast-field";
			html += '<div class="' + cls + '">';
			if (f.type === "checkbox") {
				var checked = (v === true || v === "1" || v === 1 || v === "true" || v === "on");
				html += '<label class="ast-field" style="justify-content:flex-end"><span>' + esc(f.label) + '</span>' +
					'<span class="ast-check" style="min-height:32px"><input type="checkbox" name="' +
					esc(f.name) + '"' + (checked ? " checked" : "") + "> " + esc(f.hint || "启用") + "</span></label>";
			} else {
				html += '<label for="f-' + esc(f.name) + '">' + esc(f.label) +
					(f.required ? ' <span class="ast-req">*</span>' : "") + "</label>";
				if (f.type === "select") {
					html += '<select class="ast-select" name="' + esc(f.name) + '" id="f-' + esc(f.name) + '">';
					(f.options || []).forEach(function (o) {
						var val = typeof o === "string" ? o : o.value;
						var lbl = typeof o === "string" ? o : o.label;
						html += '<option value="' + esc(val) + '"' +
							(String(v) === String(val) ? " selected" : "") + ">" + esc(lbl) + "</option>";
					});
					html += "</select>";
				} else if (f.type === "textarea") {
					html += '<textarea class="ast-input" rows="' + (f.rows || 3) +
						'" name="' + esc(f.name) + '" id="f-' + esc(f.name) + '"' +
						(f.placeholder ? ' placeholder="' + esc(f.placeholder) + '"' : "") +
						">" + esc(v) + "</textarea>";
				} else {
					html += '<input class="ast-input" type="' + (f.type || "text") +
						'" name="' + esc(f.name) + '" id="f-' + esc(f.name) + '" value="' + esc(v) + '"' +
						(f.required ? " required" : "") + (f.step ? ' step="' + esc(f.step) + '"' : "") +
						(f.placeholder ? ' placeholder="' + esc(f.placeholder) + '"' : "") + ">";
				}
			}
			if (f.help) html += '<span class="ast-panel-note">' + esc(f.help) + "</span>";
			html += "</div>";
		});
		if (values.id) html += '<input type="hidden" name="id" value="' + esc(values.id) + '">';
		html += "</div></form>";

		showModal(title, html, [
			{ label: "取消", cls: "ast-btn", close: true },
			{
				label: "保存并应用", cls: "ast-btn ast-btn-primary",
				action: function () {
					var form = document.getElementById("ast-form");
					var data = {};
					var valid = true;
					fields.forEach(function (f) {
						var el = form.elements[f.name];
						if (!el) return;
						if (f.type === "checkbox") {
							data[f.name] = el.checked ? "1" : "0";
						} else {
							data[f.name] = el.value;
							if (f.required && !el.value.trim()) valid = false;
							if (f.type === "textarea") data[f.name] = el.value.replace(/\r\n/g, "\n");
						}
					});
					if (!valid) {
						toast("请填写必填项", "bad");
						return;
					}
					if (values.id) data.id = values.id;
					submitFn(data, closeModal);
				}
			}
		]);
	}

	function openFormModal(title, fields, values, op, after) {
		openActionModal(title, fields, values, function (data, close) {
			request(op, data, function (res) {
				if (res.ok) {
					close();
					toast(res.message || "已保存", "ok");
					if (after) after();
				}
			});
		});
	}

	var EXT_FIELDS = [
		{ name: "number", label: "分机号", required: true, help: "例如 1001，用于内部分机互拨" },
		{ name: "secret", label: "SIP 密码", required: true },
		{ name: "display_name", label: "显示名称" },
		{ name: "context", label: "Context", default: "luci-internal" },
		{ name: "codecs", label: "编解码", default: "ulaw,alaw,g722,g729",
			help: "逗号分隔；音频可用：ulaw,alaw,g722,g726,g729,gsm,ilbc,speex,opus；视频已启用 H.264/H.263 直通" },
		{ name: "max_contacts", label: "最大注册数", type: "number", default: "2" },
		{ name: "dtmf_mode", label: "DTMF 模式", type: "select",
			options: ["rfc4733", "inband", "info", "auto"], default: "rfc4733" },
		{ name: "enabled", label: "状态", type: "checkbox", default: "1", hint: "启用此分机" }
	];

	var TRUNK_FIELDS = [
		{ name: "name", label: "中继标识", required: true, help: "字母、数字、下划线或连字符" },
		{ name: "host", label: "运营商主机 / IP", required: true, help: "例如 sip.provider.com" },
		{ name: "port", label: "SIP 端口", type: "number", default: "5060" },
		{ name: "username", label: "认证用户名" },
		{ name: "secret", label: "认证密码" },
		{ name: "from_user", label: "From 用户" },
		{ name: "from_domain", label: "From 域" },
		{ name: "codecs", label: "编解码", default: "ulaw,alaw,g722,g729",
			help: "逗号分隔；音频可用：ulaw,alaw,g722,g726,g729,gsm,ilbc,speex,opus；视频已启用 H.264/H.263 直通" },
		{ name: "auth_user", label: "注册认证用户名", full: true,
			help: "IMS 常用完整用户名，如 +8613800138000@gd.ctcims.cn；留空则同认证用户名" },
		{ name: "register_host", label: "注册服务器（可选）",
			help: "与主机不同时填写；留空使用上方主机地址（Outbound 服务器）" },
		{ name: "expiration", label: "注册有效期(秒)", type: "number", default: "3600" },
		{ name: "context", label: "呼入 Context", default: "luci-trunk" },
		{ name: "insecure", label: "insecure", type: "select", default: "invite",
			options: ["port,invite", "invite", "port", "very", "no"],
			help: "chan_sip 对端匹配策略；PJSIP 下由 identify/match 实现" },
		{ name: "dtmf_mode", label: "中继 DTMF 模式", type: "select", default: "",
			options: [{ value: "", label: "跟随全局 dtmfmode" },
				{ value: "rfc2833", label: "rfc2833 / RFC4733" },
				{ value: "inband", label: "inband（带内）" },
				{ value: "info", label: "SIP INFO" }] },
		{ name: "canreinvite", label: "canreinvite", type: "select", default: "no",
			options: [{ value: "no", label: "no（媒体经 Asterisk，推荐）" }, { value: "yes", label: "yes（媒体直连）" }] },
		{ name: "sendrpid", label: "sendrpid", type: "select", default: "",
			options: [{ value: "", label: "未设置" }, "yes", "no"] },
		{ name: "trustrpid", label: "trustrpid", type: "select", default: "",
			options: [{ value: "", label: "未设置" }, "yes", "no"],
			help: "仅 chan_sip 生效；PJSIP 无对应项" },
		{ name: "yvhu", label: "运营商私有参数 yvhu", help: "部分光猫/IMS 配置中出现，按需填写" },
		{ name: "extra_options", label: "附加 peer 参数", type: "textarea", rows: 2, full: true,
			help: "每行一个 key = value，原样写入 [中继名] 段" },
		{ name: "protocol", label: "协议覆盖", type: "select", default: "",
			options: [{ value: "", label: "跟随全局设置" }, { value: "pjsip", label: "PJSIP" }, { value: "chan_sip", label: "chan_sip" }] },
		{ name: "register", label: "向运营商注册", type: "checkbox", hint: "启用注册（register / registration）" },
		{ name: "qualify", label: "启用链路检测", type: "checkbox", default: "1", hint: "qualify / qualify_frequency" },
		{ name: "enabled", label: "状态", type: "checkbox", default: "1", hint: "启用此中继" }
	];

	function routeFields(trunks) {
		var trunkOpts = [{ value: "", label: "（不指定中继）" }].concat((trunks || []).map(function (t) {
			return { value: t.id, label: t.name + " (" + t.host + ")" };
		}));
		return [
			{ name: "name", label: "规则名称", required: true },
			{ name: "direction", label: "方向", type: "select", default: "outbound",
				options: [
					{ value: "outbound", label: "呼出 (from internal)" },
					{ value: "inbound", label: "呼入 (from trunk)" },
					{ value: "internal", label: "内部自定义" }
				] },
			{ name: "pattern", label: "拨号模式", required: true,
				help: "Asterisk 模式，如 _1XXXXXXXXXX、_X.、1001" },
			{ name: "trunk", label: "出局中继", type: "select", options: trunkOpts,
				help: "呼出规则选择要使用的中继" },
			{ name: "target", label: "目标分机 / 通道", full: true,
				help: "呼入或内部规则的目标，多个用逗号分隔，如 1001,1002" },
			{ name: "prefix", label: "拨号前加前缀", help: "出局时在前加上该字符串" },
			{ name: "strip", label: "去掉前 N 位", type: "number", help: "出局时去掉号码前 N 位" },
			{ name: "priority", label: "优先级", type: "number", default: "10", help: "数字越小越优先" },
			{ name: "description", label: "备注", full: true },
			{ name: "enabled", label: "状态", type: "checkbox", default: "1", hint: "启用此规则" }
		];
	}

	var IMS_TEMPLATE = {
		enabled: "1", context: "default", bindport: "5060", bindaddr: "0.0.0.0",
		allowguest: "yes", nat: "no", minexpiry: "1800", maxexpiry: "3600",
		registertimeout: "30", usereqphone: "yes",
		useragent: "HUAWEI-EchoLife HS8145V5", realm: "gd.ctcims.cn",
		srvlookup: "yes", udpbindaddr: "0.0.0.0", transport: "udp",
		dtmfmode: "rfc2833", tcpenable: "no", tcpbindaddr: "0.0.0.0",
		allowoverlap: "dtmf", localnet: "192.168.1.0/255.255.255.0",
		register_line: "+86XXXXXXXXXX@gd.ctcims.cn:yourpassword:+86XXXXXXXXXX@gd.ctcims.cn@bac03.gz.gd.ctcims.cn:5060",
		auth_section: "", general_extra: ""
	};

	var IMS_TRUNK_TEMPLATE = {
		enabled: "1", name: "trunk_ims", host: "bac03.gz.gd.ctcims.cn", port: "5060",
		username: "+86XXXXXXXXXX@gd.ctcims.cn", secret: "yourpassword",
		auth_user: "+86XXXXXXXXXX@gd.ctcims.cn", from_user: "+86XXXXXXXXXX",
		from_domain: "gd.ctcims.cn", context: "external",
		codecs: "ulaw,alaw,g722,g729", register: "1", expiration: "1800",
		qualify: "1", insecure: "port,invite", dtmf_mode: "inband",
		trustrpid: "no", sendrpid: "no", canreinvite: "no", yvhu: "",
		extra_options: ""
	};

	var IMS_FIELDS = [
		{ group: "基础与监听", name: "enabled", label: "启用运营商 / IMS 参数", type: "checkbox",
			default: "0", hint: "启用后按下列参数生成配置", full: true },
		{ group: "基础与监听", name: "context", label: "默认 context", default: "default" },
		{ group: "基础与监听", name: "bindport", label: "bindport / SIP 端口", type: "number", default: "5060",
			help: "修改端口/监听地址需重启 Asterisk（PJSIP transport 不支持热重载）" },
		{ group: "基础与监听", name: "bindaddr", label: "bindaddr", default: "0.0.0.0" },
		{ group: "基础与监听", name: "udpbindaddr", label: "udpbindaddr", default: "0.0.0.0" },
		{ group: "基础与监听", name: "transport", label: "transport", type: "select",
			options: ["udp", "tcp"], default: "udp" },
		{ group: "基础与监听", name: "allowguest", label: "allowguest", type: "select",
			options: ["yes", "no"], default: "yes", help: "是否允许未认证匿名呼叫（建议生产环境设 no）" },
		{ group: "基础与监听", name: "nat", label: "nat", type: "select", default: "no",
			options: [
				{ value: "no", label: "no（路由器直接充当 SIP 服务器）" },
				{ value: "force_rport,comedia", label: "force_rport,comedia（在光猫/NAT 之后）" },
				{ value: "yes", label: "yes" }, { value: "route", label: "route" }
			], help: "仅 chan_sip 直接使用；PJSIP 由 rtp_symmetric/rewrite_contact/local_net 实现" },

		{ group: "注册与终端标识", name: "minexpiry", label: "minexpiry（最短注册有效期）", type: "number", default: "1800" },
		{ group: "注册与终端标识", name: "maxexpiry", label: "maxexpiry（最长注册有效期）", type: "number", default: "3600" },
		{ group: "注册与终端标识", name: "registertimeout", label: "registertimeout（注册超时）", type: "number", default: "30" },
		{ group: "注册与终端标识", name: "usereqphone", label: "usereqphone", type: "select",
			options: ["yes", "no"], default: "yes",
			help: "IMS 通常需要 yes；PJSIP 下为 client_uri 追加 ;user=phone" },
		{ group: "注册与终端标识", name: "useragent", label: "useragent", default: "HUAWEI-EchoLife HS8145V5",
			help: "对运营商呈现的 SIP UA；PJSIP 写入 [global] user_agent" },
		{ group: "注册与终端标识", name: "realm", label: "realm（IMS 主服务器域）", default: "gd.ctcims.cn",
			help: "宽带电话设置中的主服务器地址；PJSIP 写入 [global] default_realm" },
		{ group: "注册与终端标识", name: "srvlookup", label: "srvlookup", type: "select",
			options: ["yes", "no"], default: "yes", help: "仅 chan_sip 生效" },
		{ group: "注册与终端标识", name: "register_line", label: "register 注册行（原样）", full: true,
			placeholder: "+86XXXXXXXXXX@gd.ctcims.cn:yourpassword:+86XXXXXXXXXX@gd.ctcims.cn@bac03.gz.gd.ctcims.cn:5060",
			help: "格式：用户名:密码:认证用户名@Outbound服务器:端口；留空则由已启用的注册中继自动生成" },

		{ group: "媒体与网络", name: "dtmfmode", label: "dtmfmode", type: "select",
			options: [
				{ value: "rfc2833", label: "rfc2833（等价于 PJSIP rfc4733）" },
				{ value: "inband", label: "inband（带内）" },
				{ value: "info", label: "info（SIP INFO）" },
				{ value: "auto", label: "auto" }
			], default: "rfc2833" },
		{ group: "媒体与网络", name: "allowoverlap", label: "allowoverlap", type: "select",
			options: ["dtmf", "yes", "no"], default: "dtmf",
			help: "PJSIP 下映射为 endpoint allow_overlap = yes" },
		{ group: "媒体与网络", name: "localnet", label: "localnet（内网网段）", default: "192.168.1.0/255.255.255.0",
			help: "改为你的实际 LAN 网段；PJSIP 会自动转换成 CIDR（如 192.168.1.0/24）" },
		{ group: "媒体与网络", name: "tcpenable", label: "tcpenable", type: "select",
			options: ["no", "yes"], default: "no", help: "PJSIP 下 yes 会额外生成 TCP transport" },
		{ group: "媒体与网络", name: "tcpbindaddr", label: "tcpbindaddr", default: "0.0.0.0" },

		{ group: "扩展与自定义段", name: "auth_section", label: "[authentication] 段内容", type: "textarea",
			rows: 2, full: true, help: "可选，原样写入 sip.conf 的 [authentication] 段" },
		{ group: "扩展与自定义段", name: "general_extra", label: "[general] 附加参数", type: "textarea",
			rows: 2, full: true, help: "每行一个 key = value，原样追加到 sip.conf [general] 末尾" }
	];

	function collectImsForm() {
		var form = document.getElementById("ims-form");
		if (!form) return null;
		var data = {};
		IMS_FIELDS.forEach(function (f) {
			var el = form.elements[f.name];
			if (!el) return;
			data[f.name] = f.type === "checkbox"
				? (el.checked ? "1" : "0")
				: (f.type === "textarea" ? el.value.replace(/\r\n/g, "\n") : el.value);
		});
		return data;
	}

	function applyImsValues(values) {
		var form = document.getElementById("ims-form");
		if (!form) return;
		IMS_FIELDS.forEach(function (f) {
			var el = form.elements[f.name];
			if (!el) return;
			var v = values[f.name] !== undefined && values[f.name] !== null
				? values[f.name] : (f.default !== undefined ? f.default : "");
			if (f.type === "checkbox") {
				el.checked = (v === true || v === "1" || v === 1 || v === "true" || v === "on");
			} else {
				el.value = v;
			}
		});
	}

	function renderIMS(d) {
		var ims = d.ims || {};
		var stack = d.stack || "pjsip";
		var stackNote = stack === "chan_sip"
			? "当前 SIP 栈：<b>chan_sip</b> —— 以下 [general] / register / [authentication] 参数按原样写入 sip.conf。"
			: "当前 SIP 栈：<b>PJSIP</b> —— 参数自动映射为 [global]、transport、endpoint、registration（不改写 sip.conf）。如需原样输出 chan_sip 格式，请在系统设置中切换 SIP 栈并安装 asterisk-chan-sip。";
		var html = '<div class="ast-panel"><div class="ast-panel-head"><h2>运营商 / IMS SIP 参数</h2>' +
			'<span class="ast-panel-note">按电信光猫 / IMS sip.conf 模板建模，支持 PJSIP 自动映射与 chan_sip 原样输出</span></div>' +
			'<div class="ast-panel-note" style="margin:8px 0 14px">' + stackNote + "</div>" +
			'<form id="ims-form" class="ast-form-grid">';
		var group = "";
		IMS_FIELDS.forEach(function (f) {
		if (f.group !== group) {
			group = f.group;
			html += '<div class="ast-section-title ast-full">' + esc(group) + "</div>";
		}
			var v = ims[f.name] !== undefined && ims[f.name] !== null
				? ims[f.name] : (f.default !== undefined ? f.default : "");
			var cls = f.full ? " ast-field ast-full" : " ast-field";
			html += '<div class="' + cls + '">';
			if (f.type === "checkbox") {
				var checked = (v === true || v === "1" || v === 1 || v === "true" || v === "on");
				html += '<label class="ast-field" style="justify-content:flex-start"><span>' + esc(f.label) + "</span>" +
					'<span class="ast-check" style="min-height:32px"><input type="checkbox" name="' +
					esc(f.name) + '"' + (checked ? " checked" : "") + "> " + esc(f.hint || "启用") + "</span></label>";
			} else {
				html += '<label for="ims-' + esc(f.name) + '">' + esc(f.label) + "</label>";
				if (f.type === "select") {
					html += '<select class="ast-select" name="' + esc(f.name) + '" id="ims-' + esc(f.name) + '">';
					(f.options || []).forEach(function (o) {
						var val = typeof o === "string" ? o : o.value;
						var lbl = typeof o === "string" ? o : o.label;
						html += '<option value="' + esc(val) + '"' +
							(String(v) === String(val) ? " selected" : "") + ">" + esc(lbl) + "</option>";
					});
					html += "</select>";
				} else if (f.type === "textarea") {
					html += '<textarea class="ast-input" rows="' + (f.rows || 2) +
						'" name="' + esc(f.name) + '" id="ims-' + esc(f.name) + '"' +
						(f.placeholder ? ' placeholder="' + esc(f.placeholder) + '"' : "") +
						">" + esc(v) + "</textarea>";
				} else {
					html += '<input class="ast-input" type="' + (f.type || "text") +
						'" name="' + esc(f.name) + '" id="ims-' + esc(f.name) + '" value="' + esc(v) + '"' +
						(f.placeholder ? ' placeholder="' + esc(f.placeholder) + '"' : "") + ">";
				}
			}
			if (f.help) html += '<span class="ast-panel-note">' + esc(f.help) + "</span>";
			html += "</div>";
		});
		html += '</form><div class="ast-actions">' +
			'<button type="button" class="ast-btn ast-btn-primary" data-act="ims_save">保存并应用</button>' +
			'<button type="button" class="ast-btn" data-act="ims_template">套用电信 IMS 模板</button>' +
			'<button type="button" class="ast-btn" data-act="ims_trunk">新增 / 编辑 IMS 中继</button>' +
			'<button type="button" class="ast-btn" data-act="preview">配置预览</button>' +
			"</div></div>";
		content.innerHTML = html;
	}

	function card(label, value, hint, cls) {
		return '<div class="ast-card"><div class="ast-card-label">' + esc(label) +
			'</div><div class="ast-card-value ' + (cls || "") + '">' + esc(value) +
			'</div><div class="ast-card-hint">' + esc(hint || "") + "</div></div>";
	}

	function renderStatus(d) {
		var channels = d.channels || [];
		var peers = d.peers || [];
		var exts = d.extensions || [];
		state.stack = d.stack || "pjsip";
		updateConn(d.error);
		if (d.error) {
			showAlert("无法连接 Asterisk AMI：" + d.error + "。请检查「系统设置」中的 AMI 账号，或点击上方「修复 AMI」。");
		} else {
			clearAlert();
		}

		var online = 0;
		peers.forEach(function (p) { if (p.online) online++; });
		var html = '<div class="ast-cards">' +
			card("Asterisk 状态", d.error ? "异常" : "运行中", d.error ? "AMI 连接失败" : "AMI 正常", d.error ? "bad" : "ok") +
			card("当前通话", channels.length, "活动通道数", channels.length ? "info" : "") +
			card("在线分机", online + " / " + exts.length, "已配置分机 / 在线注册", online ? "ok" : "") +
			card("今日通话", d.today_calls || 0, "来自 CDR 详单") +
			"</div>";

		html += '<div class="ast-panel">' +
			'<div class="ast-panel-head"><h2 class="ast-panel-title">实时通话</h2>' +
			'<div class="ast-panel-tools">' +
			'<label class="ast-check"><input type="checkbox" id="ast-auto"' + (state.auto ? " checked" : "") + '> 每 5 秒自动刷新</label>' +
			'<button type="button" class="ast-btn ast-btn-sm" data-act="refresh">立即刷新</button>' +
			'<button type="button" class="ast-btn ast-btn-sm" data-act="originate">发起呼叫</button>' +
			"</div></div><div class=\"ast-table-wrap\">";
		if (!channels.length) {
			html += '<div class="ast-empty">当前没有活动通话</div>';
		} else {
			html += '<table class="ast-table"><thead><tr><th>通道</th><th>主叫</th><th>被叫</th><th>状态</th><th>时长</th><th>Context</th><th>操作</th></tr></thead><tbody>';
			channels.forEach(function (c) {
				html += "<tr>" +
					'<td class="ast-mono">' + esc(c.channel) + "</td>" +
					"<td>" + esc(c.callerid_name ? c.callerid_name + " <" + c.callerid_num + ">" : (c.callerid_num || "-")) + "</td>" +
					"<td>" + esc(c.extension || "-") + "</td>" +
					"<td>" + stateBadge(c.state) + "</td>" +
					'<td class="ast-mono">' + fmtDur(c.duration) + "</td>" +
					'<td class="ast-mono">' + esc(c.context || "-") + "</td>" +
					'<td><div class="ast-actions">' +
					'<button type="button" class="ast-btn ast-btn-sm" data-act="transfer" data-channel="' + esc(c.channel) + '">转移</button>' +
					'<button type="button" class="ast-btn ast-btn-sm ast-btn-danger" data-act="hangup" data-channel="' + esc(c.channel) + '">挂断</button>' +
					"</div></td></tr>";
			});
			html += "</tbody></table>";
		}
		html += "</div></div>";

		var peerMap = {};
		peers.forEach(function (p) { peerMap[p.name] = p; });
		html += '<div class="ast-panel"><div class="ast-panel-head"><h2 class="ast-panel-title">分机注册状态</h2>' +
			'<span class="ast-panel-note">SIP 栈：' + esc(state.stack === "chan_sip" ? "chan_sip" : "PJSIP") +
			" · 服务器时间 " + esc(d.server_time || "") + '</span></div><div class="ast-table-wrap">';
		if (!exts.length && !peers.length) {
			html += '<div class="ast-empty">尚未配置分机，请到「分机管理」添加</div>';
		} else {
			html += '<table class="ast-table"><thead><tr><th>分机号</th><th>显示名称</th><th>状态</th><th>地址 / Contact</th><th>操作</th></tr></thead><tbody>';
			var shown = {};
			exts.forEach(function (e) {
				var p = peerMap[e.number] || {};
				shown[e.number] = true;
				html += "<tr>" +
					'<td class="ast-mono"><strong>' + esc(e.number) + "</strong></td>" +
					"<td>" + esc(e.display_name || "-") + "</td>" +
					"<td>" + (e.enabled === "0" ? badge("已停用", "") : peerBadge(p)) + "</td>" +
					'<td class="ast-mono">' + esc((p.online && (p.host || p.contact)) || "-") + "</td>" +
					'<td><button type="button" class="ast-btn ast-btn-sm" data-act="dial" data-source="' +
					esc(e.number) + '">呼叫</button></td></tr>';
			});
			peers.forEach(function (p) {
				if (shown[p.name]) return;
				html += "<tr>" +
					'<td class="ast-mono">' + esc(p.name) + "</td>" +
					"<td>未纳入本界面管理</td>" +
					"<td>" + peerBadge(p) + "</td>" +
					'<td class="ast-mono">' + esc(p.host || "-") + "</td>" +
					'<td><button type="button" class="ast-btn ast-btn-sm" data-act="dial" data-source="' +
					esc(p.name) + '">呼叫</button></td></tr>';
			});
			html += "</tbody></table>";
		}
		html += "</div></div>";
		content.innerHTML = html;
	}

	function renderExtensions(d) {
		var items = d.items || [], peers = d.peers || [];
		if (d.stack) state.stack = d.stack;
		updateConn(d.error);
		var peerMap = {};
		peers.forEach(function (p) { peerMap[p.name] = p; });
		var html = '<div class="ast-panel"><div class="ast-panel-head">' +
			'<h2 class="ast-panel-title">SIP 分机 (' + items.length + ")</h2>" +
			'<div class="ast-panel-tools">' +
			'<button type="button" class="ast-btn ast-btn-sm" data-act="preview">查看生成的配置</button>' +
			'<button type="button" class="ast-btn ast-btn-sm" data-act="apply">应用配置</button>' +
			'<button type="button" class="ast-btn ast-btn-primary ast-btn-sm" data-act="ext_add">+ 新增分机</button>' +
			"</div></div><div class=\"ast-table-wrap\">";
		if (!items.length) {
			html += '<div class="ast-empty">还没有分机，点击右上角「新增分机」开始配置</div>';
		} else {
			html += '<table class="ast-table"><thead><tr><th>分机号</th><th>显示名称</th><th>Context</th><th>编解码</th><th>最大注册</th><th>在线</th><th>启用</th><th>操作</th></tr></thead><tbody>';
			items.forEach(function (e) {
				html += "<tr>" +
					'<td class="ast-mono"><strong>' + esc(e.number) + "</strong></td>" +
					"<td>" + esc(e.display_name || "-") + "</td>" +
					'<td class="ast-mono">' + esc(e.context || "-") + "</td>" +
					'<td class="ast-mono">' + esc(e.codecs || "-") + "</td>" +
					"<td>" + esc(e.max_contacts || "2") + "</td>" +
					"<td>" + peerBadge(peerMap[e.number]) + "</td>" +
					"<td>" + (e.enabled === "0" ? badge("停用", "") : badge("启用", "ok")) + "</td>" +
					'<td><div class="ast-actions">' +
					'<button type="button" class="ast-btn ast-btn-sm" data-act="ext_edit" data-id="' + esc(e.id) + '">编辑</button>' +
					'<button type="button" class="ast-btn ast-btn-sm ast-btn-danger" data-act="ext_del" data-id="' + esc(e.id) + '" data-label="' + esc(e.number) + '">删除</button>' +
					"</div></td></tr>";
			});
			html += "</tbody></table>";
		}
		html += '</div><div class="ast-panel-body ast-panel-note">' +
			"保存分机后会自动更新 <code>" + esc(state.stack === "chan_sip" ? "/etc/asterisk/sip.conf" : "/etc/asterisk/pjsip.conf") +
			"</code> 的托管区块并重载 Asterisk；托管区块之外的手写配置不会被覆盖。" +
			"</div></div>";
		content.innerHTML = html;
	}

	function renderRoutes(trunks, routes, extensions, stack) {
		state.stack = stack || "pjsip";
		var html = '<div class="ast-panel"><div class="ast-panel-head">' +
			'<h2 class="ast-panel-title">SIP 中继 (' + trunks.length + ")</h2>" +
			'<div class="ast-panel-tools">' +
			'<button type="button" class="ast-btn ast-btn-sm" data-act="apply">应用配置</button>' +
			'<button type="button" class="ast-btn ast-btn-primary ast-btn-sm" data-act="trunk_add">+ 新增中继</button>' +
			"</div></div><div class=\"ast-table-wrap\">";
		if (!trunks.length) {
			html += '<div class="ast-empty">还没有 SIP 中继</div>';
		} else {
			html += '<table class="ast-table"><thead><tr><th>标识</th><th>主机</th><th>端口</th><th>用户名</th><th>注册</th><th>协议</th><th>启用</th><th>操作</th></tr></thead><tbody>';
			trunks.forEach(function (t) {
				html += "<tr>" +
					'<td class="ast-mono"><strong>' + esc(t.name) + "</strong></td>" +
					'<td class="ast-mono">' + esc(t.host) + "</td>" +
					"<td>" + esc(t.port || "5060") + "</td>" +
					"<td>" + esc(t.username || "-") + "</td>" +
					"<td>" + (t.register === "1" ? badge("注册", "info") : badge("静态", "")) + "</td>" +
					"<td>" + esc(t.protocol && t.protocol !== "" ? t.protocol : (stack === "chan_sip" ? "chan_sip" : "pjsip")) + "</td>" +
					"<td>" + (t.enabled === "0" ? badge("停用", "") : badge("启用", "ok")) + "</td>" +
					'<td><div class="ast-actions">' +
					'<button type="button" class="ast-btn ast-btn-sm" data-act="trunk_edit" data-id="' + esc(t.id) + '">编辑</button>' +
					'<button type="button" class="ast-btn ast-btn-sm ast-btn-danger" data-act="trunk_del" data-id="' + esc(t.id) + '" data-label="' + esc(t.name) + '">删除</button>' +
					"</div></td></tr>";
			});
			html += "</tbody></table>";
		}
		html += "</div></div>";

		html += '<div class="ast-panel"><div class="ast-panel-head">' +
			'<h2 class="ast-panel-title">拨号规则 (' + routes.length + ")</h2>" +
			'<div class="ast-panel-tools">' +
			'<button type="button" class="ast-btn ast-btn-sm" data-act="preview">查看生成的配置</button>' +
			'<button type="button" class="ast-btn ast-btn-primary ast-btn-sm" data-act="route_add">+ 新增规则</button>' +
			"</div></div><div class=\"ast-table-wrap\">";
		if (!routes.length) {
			html += '<div class="ast-empty">还没有拨号规则。呼出规则把内部分机引向中继，呼入规则把来电引向分机。</div>';
		} else {
			html += '<table class="ast-table"><thead><tr><th>名称</th><th>方向</th><th>拨号模式</th><th>中继</th><th>目标</th><th>前缀/去位</th><th>优先级</th><th>启用</th><th>操作</th></tr></thead><tbody>';
			var trunkById = {}, extById = {};
			trunks.forEach(function (t) { trunkById[t.id] = t.name; });
			(extensions || []).forEach(function (e) { extById[e.id] = e.number; });
			var dirLabel = { outbound: "呼出", inbound: "呼入", internal: "内部" };
			routes.forEach(function (r) {
				var tr = trunkById[r.trunk] || "-";
				var target = r.target || "-";
				if (r.direction === "inbound" && r.target) {
					var parts = r.target.split(/[,;\s]+/).filter(Boolean).map(function (n) {
						return extById[n] || n;
					});
					target = parts.join(", ");
				}
				html += "<tr>" +
					"<td><strong>" + esc(r.name || "-") + "</strong>" +
					(r.description ? '<div class="ast-panel-note">' + esc(r.description) + "</div>" : "") + "</td>" +
					"<td>" + badge(dirLabel[r.direction] || r.direction, r.direction === "inbound" ? "info" : "") + "</td>" +
					'<td class="ast-mono">' + esc(r.pattern) + "</td>" +
					"<td>" + esc(tr) + "</td>" +
					"<td>" + esc(target) + "</td>" +
					'<td class="ast-mono">' + esc((r.prefix || "") + (r.strip ? "/" + r.strip : "") || "-") + "</td>" +
					"<td>" + esc(r.priority || "10") + "</td>" +
					"<td>" + (r.enabled === "0" ? badge("停用", "") : badge("启用", "ok")) + "</td>" +
					'<td><div class="ast-actions">' +
					'<button type="button" class="ast-btn ast-btn-sm" data-act="route_edit" data-id="' + esc(r.id) + '">编辑</button>' +
					'<button type="button" class="ast-btn ast-btn-sm ast-btn-danger" data-act="route_del" data-id="' + esc(r.id) + '" data-label="' + esc(r.name) + '">删除</button>' +
					"</div></td></tr>";
			});
			html += "</tbody></table>";
		}
		html += "</div></div>";
		content.innerHTML = html;
	}

	function renderCDR(stats, rows, matched) {
		var s = stats || {};
		var daily = s.daily || [];
		var maxCalls = 1;
		daily.forEach(function (d) { if (d.calls > maxCalls) maxCalls = d.calls; });
		var html = '<div class="ast-cards">' +
			card("通话总数", s.total || 0, "CDR 记录总数") +
			card("接通率", (s.answer_rate || 0) + "%", (s.answered || 0) + " 通已接通", (s.answer_rate || 0) >= 60 ? "ok" : "warn") +
			card("累计通话时长", fmtDur(s.total_duration || 0), "计费秒数合计") +
			card("平均通话时长", fmtDur(s.avg_duration || 0), "每通平均") +
			"</div>";

		html += '<div class="ast-panel"><div class="ast-panel-head"><h2 class="ast-panel-title">近 ' +
			daily.length + ' 日通话趋势</h2><span class="ast-panel-note">按通话通数统计</span></div>' +
			'<div class="ast-panel-body"><div class="ast-bars">';
		daily.forEach(function (d) {
			var h = Math.max(3, Math.round(d.calls / maxCalls * 105));
			html += '<div class="ast-bar-col" title="' + esc(d.date) + "：" + d.calls + " 通 / " + fmtDur(d.duration) + '">' +
				'<span class="ast-bar-count">' + d.calls + "</span>" +
				'<div class="ast-bar" style="height:' + h + 'px"></div>' +
				'<span class="ast-bar-label">' + esc(d.date) + "</span></div>";
		});
		html += "</div></div></div>";

		var f = state.cdrFilter;
		html += '<div class="ast-panel"><div class="ast-panel-head"><h2 class="ast-panel-title">通话详单</h2>' +
			'<span class="ast-panel-note">共 ' + (matched || 0) + " 条匹配记录</span></div>" +
			'<div class="ast-panel-body"><div class="ast-filters">' +
			'<div class="ast-field"><label>分机号</label><input class="ast-input" id="cdr-ext" value="' + esc(f.extension) + '" placeholder="如 1001"></div>' +
			'<div class="ast-field"><label>日期</label><input class="ast-input" type="date" id="cdr-date" value="' + esc(f.date) + '"></div>' +
			'<div class="ast-field"><label>状态</label><select class="ast-select" id="cdr-disp">' +
			["", "ANSWERED", "NO ANSWER", "BUSY", "FAILED"].map(function (v) {
				var label = { "": "全部", "ANSWERED": "已接通", "NO ANSWER": "未接", "BUSY": "忙", "FAILED": "失败" }[v];
				return '<option value="' + v + '"' + (f.disposition === v ? " selected" : "") + ">" + label + "</option>";
			}).join("") + "</select></div>" +
			'<div class="ast-field"><label>关键字</label><input class="ast-input" id="cdr-kw" value="' + esc(f.keyword) + '" placeholder="号码 / 主叫"></div>' +
			'<button type="button" class="ast-btn ast-btn-primary" data-act="cdr_query">查询</button>' +
			'<button type="button" class="ast-btn" data-act="cdr_export">导出 CSV</button>' +
			'<button type="button" class="ast-btn" data-act="cdr_reset">重置</button>' +
			"</div></div><div class=\"ast-table-wrap\">";

		if (!rows || !rows.length) {
			html += '<div class="ast-empty">没有符合条件的通话记录</div>';
		} else {
			html += '<table class="ast-table"><thead><tr><th>开始时间</th><th>主叫</th><th>被叫</th><th>主叫 ID</th><th>接通</th><th>通话时长</th><th>状态</th><th>通道</th></tr></thead><tbody>';
			rows.forEach(function (r) {
				html += "<tr>" +
					'<td class="ast-mono">' + esc(r.start || "-") + "</td>" +
					'<td class="ast-mono">' + esc(r.src || "-") + "</td>" +
					'<td class="ast-mono">' + esc(r.dst || "-") + "</td>" +
					"<td>" + esc(r.clid || "-") + "</td>" +
					'<td class="ast-mono">' + (r.answer && r.answer !== "0000-00-00 00:00:00" ? esc(r.answer) : "-") + "</td>" +
					'<td class="ast-mono">' + fmtDur(r.billsec) + "</td>" +
					"<td>" + dispBadge(r.disposition) + "</td>" +
					'<td class="ast-mono">' + esc(r.channel || "-") + "</td></tr>";
			});
			html += "</tbody></table>";
		}
		html += "</div></div>";
		content.innerHTML = html;
	}

	function openPreview() {
		request("config_preview", {}, function (d) {
			if (!d.ok) return;
			var files = Object.keys(d.files || {});
			if (!files.length) return;
			var tabs = '<div class="ast-code-tabs">' + files.map(function (p, i) {
				return '<button type="button" class="ast-btn ast-btn-sm' + (i === 0 ? " ast-btn-primary" : "") +
					'" data-preview="' + esc(p) + '">' + esc(p) + "</button>";
			}).join("") + "</div>";
			showModal("生成的 Asterisk 配置", tabs + '<pre class="ast-code" id="ast-code-view">' +
				esc(d.files[files[0]]) + "</pre>", [
				{ label: "关闭", cls: "ast-btn", close: true },
				{ label: "立即应用并重载", cls: "ast-btn ast-btn-primary", action: function () {
					closeModal();
					request("apply", {}, function (r) {
						if (r.ok) toast(r.message || "已应用", "ok");
					});
				} }
			]);
			modalBody.onclick = function (e) {
				var path = e.target && e.target.getAttribute("data-preview");
				if (!path) return;
				var view = document.getElementById("ast-code-view");
				if (view) view.textContent = d.files[path];
				Array.prototype.forEach.call(modalBody.querySelectorAll("[data-preview]"), function (b) {
					b.className = "ast-btn ast-btn-sm" + (b.getAttribute("data-preview") === path ? " ast-btn-primary" : "");
				});
			};
		});
	}

	function loadTab() {
		clearInterval(state.timer);
		var tab = state.tab;
		Array.prototype.forEach.call(document.querySelectorAll(".ast-tab"), function (el) {
			var isLink = el.classList.contains("ast-tab-link");
			el.className = "ast-tab" + (isLink ? " ast-tab-link" : "") +
				(el.getAttribute("data-tab") === tab ? " active" : "");
		});
		var titles = {
			status: "实时状态与通话监控",
			extensions: "SIP 分机与账号管理",
			routes: "SIP 中继与拨号计划",
			cdr: "CDR 通话记录与统计",
			ims: "运营商 / IMS SIP 参数配置"
		};
		subtitle.textContent = titles[tab] || "OpenWrt 电话交换系统管理";
		content.innerHTML = loading();

		if (tab === "status") {
			request("status", {}, function (d) {
				if (d.ok) renderStatus(d);
			});
		} else if (tab === "extensions") {
			request("extensions_list", {}, function (d) {
				if (d.ok) renderExtensions(d);
			});
		} else if (tab === "routes") {
			request("trunks_list", {}, function (td) {
				if (!td.ok) return;
				request("routes_list", {}, function (rd) {
					if (rd.ok) renderRoutes(td.items, rd.items, rd.extensions, td.stack);
				});
			});
		} else if (tab === "cdr") {
			request("cdr_stats", { days: 7 }, function (sd) {
				if (!sd.ok) return;
				request("cdr_query", state.cdrFilter, function (qd) {
					if (qd.ok) renderCDR(sd.stats, qd.rows, qd.matched);
				});
			});
		} else if (tab === "ims") {
			request("ims_get", {}, function (d) {
				if (d.ok) renderIMS(d);
			});
		}
		if (tab === "status" && state.auto) {
			state.timer = setInterval(function () {
				request("status", {}, function (d) {
					if (d.ok && state.tab === "status") renderStatus(d);
				}, true);
			}, 5000);
		}
	}

	function changeTab(tab) {
		state.tab = tab;
		var base = window.location.pathname.replace(/\/[^\/]*$/, "");
		window.history.replaceState(null, "", base + "/" + tab);
		loadTab();
	}

	document.getElementById("ast-tabs").addEventListener("click", function (e) {
		var el = e.target.closest("[data-tab]");
		if (el && el.tagName !== "A") {
			e.preventDefault();
			changeTab(el.getAttribute("data-tab"));
		}
	});

	document.getElementById("ast-settings-link").href = SETTINGS;

	document.getElementById("ast-reload-btn").addEventListener("click", function () {
		request("reload", { target: "all" }, function (d) {
			if (d.ok) toast("Asterisk 已重载", "ok");
		});
	});
	document.getElementById("ast-fixami-btn").addEventListener("click", function () {
		request("fix_ami", {}, function (d) {
			if (d.ok) toast("manager.conf 已修复，如 AMI 原先未启用请重启 Asterisk", "ok");
		});
	});
	document.getElementById("ast-preview-btn").addEventListener("click", openPreview);

	content.addEventListener("change", function (e) {
		if (e.target && e.target.id === "ast-auto") {
			state.auto = e.target.checked;
			if (state.tab === "status") loadTab();
		}
	});

	content.addEventListener("click", function (e) {
		var btn = e.target.closest("[data-act]");
		if (!btn) return;
		var act = btn.getAttribute("data-act");
		var id = btn.getAttribute("data-id");
		var label = btn.getAttribute("data-label");

		if (act === "refresh") {
			loadTab();
		} else if (act === "preview") {
			openPreview();
		} else if (act === "ims_save") {
			var imsData = collectImsForm();
			if (!imsData) return;
			request("ims_save", imsData, function (d) {
				if (d.ok) { toast(d.message || "IMS 参数已保存并应用", "ok"); loadTab(); }
			});
		} else if (act === "ims_template") {
			applyImsValues(IMS_TEMPLATE);
			toast("已填入电信 IMS 模板，请替换占位号码和密码后保存", "ok");
		} else if (act === "ims_trunk") {
			request("trunks_list", {}, function (d) {
				var existing = (d.items || []).filter(function (t) { return t.name === "trunk_ims"; })[0];
				openFormModal(existing ? "编辑 IMS 中继" : "新增 IMS 中继",
					TRUNK_FIELDS, existing || IMS_TRUNK_TEMPLATE, "trunk_save", loadTab);
			});
		} else if (act === "apply") {
			request("apply", {}, function (d) {
				if (d.ok) toast(d.message || "已应用", "ok");
			});
		} else if (act === "hangup") {
			var ch = btn.getAttribute("data-channel");
			if (window.confirm("确定要挂断通道 " + ch + " 吗？")) {
				request("hangup", { channel: ch }, function (d) {
					if (d.ok) { toast("已发送挂断", "ok"); loadTab(); }
				});
			}
		} else if (act === "transfer") {
			var txChannel = btn.getAttribute("data-channel");
			openActionModal("转移通话", [
				{ name: "extension", label: "目标分机", required: true,
					help: "将通话 " + txChannel + " 转接到此分机" }
			], {}, function (data, close) {
				request("transfer", { channel: txChannel, extension: data.extension }, function (res) {
					if (res.ok) { close(); toast("通话已转移", "ok"); loadTab(); }
				});
			});
		} else if (act === "dial") {
			var dipSource = btn.getAttribute("data-source") || "";
			openActionModal("发起呼叫", [
				{ name: "source", label: "主叫分机", required: true, default: dipSource },
				{ name: "destination", label: "被叫号码", required: true,
					help: "内部分机号或拨号计划匹配的号码" }
			], {}, function (data, close) {
				request("originate", { source: data.source, destination: data.destination }, function (res) {
					if (res.ok) { close(); toast("呼叫已发起", "ok"); loadTab(); }
				});
			});
		} else if (act === "ext_add" || act === "ext_edit") {
			var extData = {};
			if (act === "ext_edit") {
				request("extensions_list", {}, function (d) {
					(d.items || []).forEach(function (item) {
						if (item.id === id) extData = item;
					});
					openFormModal("编辑分机", EXT_FIELDS, extData, "extension_save", loadTab);
				});
			} else {
				openFormModal("新增分机", EXT_FIELDS, { enabled: "1" }, "extension_save", loadTab);
			}
		} else if (act === "ext_del") {
			if (window.confirm("确定删除分机 " + label + " 并应用配置吗？")) {
				request("extension_delete", { id: id }, function (d) {
					if (d.ok) { toast("分机已删除", "ok"); loadTab(); }
				});
			}
		} else if (act === "trunk_add" || act === "trunk_edit") {
			var trData = {};
			if (act === "trunk_edit") {
				request("trunks_list", {}, function (d) {
					(d.items || []).forEach(function (item) {
						if (item.id === id) trData = item;
					});
					openFormModal("编辑中继", TRUNK_FIELDS, trData, "trunk_save", loadTab);
				});
			} else {
				openFormModal("新增中继", TRUNK_FIELDS, { enabled: "1", qualify: "1" }, "trunk_save", loadTab);
			}
		} else if (act === "trunk_del") {
			if (window.confirm("确定删除中继 " + label + " 并应用配置吗？")) {
				request("trunk_delete", { id: id }, function (d) {
					if (d.ok) { toast("中继已删除", "ok"); loadTab(); }
				});
			}
		} else if (act === "route_add" || act === "route_edit") {
			request("routes_list", {}, function (d) {
				var rData = {};
				if (act === "route_edit") {
					(d.items || []).forEach(function (item) {
						if (item.id === id) rData = item;
					});
				} else {
					rData = { enabled: "1", direction: "outbound", priority: "10" };
				}
				openFormModal(act === "route_edit" ? "编辑拨号规则" : "新增拨号规则",
					routeFields(d.trunks), rData, "route_save", loadTab);
			});
		} else if (act === "route_del") {
			if (window.confirm("确定删除规则 " + label + " 并应用配置吗？")) {
				request("route_delete", { id: id }, function (d) {
					if (d.ok) { toast("规则已删除", "ok"); loadTab(); }
				});
			}
		} else if (act === "cdr_query" || act === "cdr_reset") {
			state.cdrFilter = act === "cdr_reset"
				? { extension: "", date: "", disposition: "", keyword: "", limit: "100" }
				: {
					extension: (document.getElementById("cdr-ext") || {}).value || "",
					date: (document.getElementById("cdr-date") || {}).value || "",
					disposition: (document.getElementById("cdr-disp") || {}).value || "",
					keyword: (document.getElementById("cdr-kw") || {}).value || "",
					limit: "100"
				};
			loadTab();
		} else if (act === "cdr_export") {
			state.cdrFilter.extension = (document.getElementById("cdr-ext") || {}).value || "";
			state.cdrFilter.date = (document.getElementById("cdr-date") || {}).value || "";
			state.cdrFilter.disposition = (document.getElementById("cdr-disp") || {}).value || "";
			state.cdrFilter.keyword = (document.getElementById("cdr-kw") || {}).value || "";
			var q = ["op=cdr_export"];
			["extension", "date", "disposition", "keyword"].forEach(function (k) {
				if (state.cdrFilter[k]) q.push(k + "=" + encodeURIComponent(state.cdrFilter[k]));
			});
			window.location.href = API + "?" + q.join("&");
		}
	});

	state.tab = currentTab();
	loadTab();

	function currentTab() {
		var p = window.location.pathname;
		if (p.indexOf("/extensions") !== -1) return "extensions";
		if (p.indexOf("/routes") !== -1) return "routes";
		if (p.indexOf("/cdr") !== -1) return "cdr";
		if (p.indexOf("/ims") !== -1) return "ims";
		return "status";
	}
})();
