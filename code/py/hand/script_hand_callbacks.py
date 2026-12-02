"""
xmas · hand/script_hand —— 手势 → 聚合度目标（每帧运行，Script CHOP）

张开度 open = 五个指尖（4, 8, 12, 16, 20）到手腕（0）的平均距离 ÷ 手掌大小（0 到 9 的距离）
  距离按摄像头的实际宽高比算（x 乘 1280/720），人离镜头远近不影响。
去抖：
  1) One Euro 滤波（只在插件送来新数据时更新，约 30 次/秒）：手静止时截止频率低 → 稳；手快动时自动提高 → 跟手
  2) 回差（backlash）：归一化张开度只有超出 ±BAND 才跟着动 → 手停着不动时目标值完全不变
映射：n = (open − 握拳值) / (张开值 − 握拳值)，两端各留死区 Handdeadzone，
      t = clamp((n − dz) / (1 − 2·dz), 0, 1)，手的目标 = 1 − t（握拳 = 1 成树，张开 = 0 散开）
  握拳值 / 张开值来自标定（control 的 Calibrate）。
有没有手（M5 去抖）：有手时连续丢失超过 0.5 秒才算离开（3 秒保持从丢失那一刻算起）；
  离开后要连续检测到 0.3 秒才算回来，一闪而过的检测不重置保持计时。
摄像头：Handcontrol 关掉时 SetCamera(False) 停掉插件（摄像头释放），打开时 SetCamera(True) 恢复（control/parexec_control 调用）。
看门狗：识别结果超过 5 秒没更新（插件卡住）就自动重启一次摄像头，两次之间至少隔 20 秒。
优先级（mode）：
  0 空格 / 手动：目标 = control 的 Gather
  1 手在画面里：目标 = 手的目标（空格暂时失效）
  2 手刚离开：保持离开时的目标，最多 Handholdtime 秒（3 秒）
  3 超时后慢慢回到树：把 Gather 设成 1，并让 motion/lag_gather 用较慢的速度走（g 到 1 后回到 0）
  Handcontrol 关掉时始终是 0。
g 的限速跟随也在这里（不经过 Lag CHOP，避免读自己下游的 g 造成循环依赖）：
  聚拢最快 2.5 秒走完全程，散开最快 1.8 秒（mode 3 回树时聚拢放慢到 4 秒），两端再柔化 0.08 秒。
  手慢慢握 → 目标慢慢变 → g 跟着慢慢长；猛一握拳 → 目标一下到 1 → g 按限速完整播放一次从下往上长。
dir：目标比当前 g 大 → 1（聚），小 → 0（散），相等时保持，再平滑 0.25 秒。
打开工程时 control/exec_start 调 ResetTo(1)：g 直接是 1（完整的树）。
相机环绕：手（9 号点，中指根）的水平位置 → ±Orbitmax 度，平滑 0.35 秒；手离开后 1.5 秒内缓回 0。

标定（Calibrate）：握拳 3 秒 → 张开 3 秒，记录这两段里张开度的实际分布，
  中位数写进 Handfist / Handopen；小窗里显示中文提示和倒计时。

输出通道：g dir target mode present(去抖后) raw_present open_raw open n target_hand orbit lost hx fist_score palm_score cal
"""

import math

JOINTS = ('wrist', 'thumb_cmc', 'thumb_mcp', 'thumb_ip', 'thumb_tip',
          'index_finger_mcp', 'index_finger_pip', 'index_finger_dip', 'index_finger_tip',
          'middle_finger_mcp', 'middle_finger_pip', 'middle_finger_dip', 'middle_finger_tip',
          'ring_finger_mcp', 'ring_finger_pip', 'ring_finger_dip', 'ring_finger_tip',
          'pinky_mcp', 'pinky_pip', 'pinky_dip', 'pinky_tip')
TIPS = (4, 8, 12, 16, 20)
BAND = 0.03                     # 回差（归一化张开度）
EURO_MINCUT, EURO_BETA, EURO_DCUT = 1.2, 0.8, 1.0
ORBIT_TAU_HAND, ORBIT_TAU_BACK = 0.35, 1.5
G_SOFT = 0.08                   # g 两端柔化（秒）
DIR_TAU = 0.25                  # 方向平滑（秒）
DROP_GRACE = 0.5                # 检测短暂丢失不超过这么久，不算手离开（M5）
BACK_CONFIRM = 0.3              # 手离开后，要连续检测到这么久才算回来（M5）

S = {'prev_t': None, 'key': None, 'last_sample_t': None,
     'g': 1.0, 'g_rl': 1.0, 'dir_s': 1.0, 'target': 1.0,
     'hand_on': False, 'present_t': 0.0, 'absent_t': 999.0,
     'n_f': None, 'dn_f': 0.0, 'n_b': None, 'open_raw': 0.0, 'open_f': 0.0,
     'target_hand': 1.0, 'mode': 0, 'lost': 0.0, 'orbit': 0.0, 'orbit_tgt': 0.0, 'hx': 0.5,
     'dir': 1.0, 'present': False, 'scores': (0.0, 0.0), 'cal': None, 'prompt': None}
CAL_PHASES = (('ready_fist', 3.0), ('fist', 3.0), ('ready_open', 2.0), ('open', 3.0), ('done', 5.0))
CAL_LAST = {}


def _alpha(cutoff, dt):
	tau = 1.0 / (2.0 * math.pi * max(cutoff, 1e-3))
	return 1.0 / (1.0 + tau / max(dt, 1e-4))


def _read_hand():
	"""插件这一帧的手：返回 (21 个点 [(x, y)], (握拳分, 张开分))；没有手返回 (None, …)。
	插件只有约 30 次/秒的新数据：先读 4 个通道判断有没有变，没变就直接用上一次的结果（省一半的 Python 开销）。"""
	ht = op('hand_tracking')
	hp = ht.op('helpers')
	act = hp['h1:hand_active'] if hp is not None else None
	if act is None or act[0] < 0.5:
		S['last_read'] = None
		return None, (0.0, 0.0)
	nd = ht.op('normalized_data')
	q = (nd['h1:wrist:x'], nd['h1:wrist:y'], nd['h1:middle_finger_mcp:y'], nd['h1:middle_finger_tip:y'])
	if any(c is None for c in q):
		S['last_read'] = None
		return None, (0.0, 0.0)
	qk = tuple(c[0] for c in q)
	if S.get('last_read') is not None and S.get('last_qk') == qk:
		return S['last_read']
	pts = []
	for j in JOINTS:
		cx, cy = nd['h1:%s:x' % j], nd['h1:%s:y' % j]
		if cx is None or cy is None:
			return None, (0.0, 0.0)
		pts.append((cx[0], cy[0]))
	g = ht.op('gestures')
	fs = g['h1:Closed_Fist'] if g is not None else None
	ps = g['h1:Open_Palm'] if g is not None else None
	res = (pts, ((fs[0] if fs is not None else 0.0), (ps[0] if ps is not None else 0.0)))
	S['last_read'] = res
	S['last_qk'] = qk
	return res


def Openness(pts, aspect):
	def d(a, b):
		return math.hypot((pts[a][0] - pts[b][0]) * aspect, pts[a][1] - pts[b][1])
	palm = d(0, 9)
	if palm < 1e-4:
		return None
	return sum(d(0, t) for t in TIPS) / len(TIPS) / palm


def _set_prompt(text):
	if S['prompt'] != text:
		S['prompt'] = text
		t = op('text_prompt')
		if t is not None:
			t.par.text = text


def ResetTo(value=1.0):
	"""直接把 g 放到某个值（打开工程时用：一打开就是完整的树，不从星尘长出来）。"""
	v = min(max(float(value), 0.0), 1.0)
	S['g'] = S['g_rl'] = S['target'] = v
	S['dir'] = S['dir_s'] = 1.0 if v >= 0.5 else 0.0
	S['mode'] = 0
	S['lost'] = 0.0
	return v


def SetCamera(on):
	"""摄像头开关（M5）：Handcontrol 关 → 停掉插件内部的浏览器（插件停止，摄像头约 1 秒内释放）；
	开 → 恢复，并每 2 秒通过 websocket 发一次「用这个摄像头」，直到识别真正开始（最多 60 秒）。
	（插件网页重新加载后，不收到这条消息就不会开始识别——手电筒项目实测过。）"""
	mp = op('MediaPipe')
	wb = mp.op('webBrowser1') if mp is not None else None
	if wb is None:
		return False
	if on:
		if not wb.par.Active.eval():
			wb.par.Active = True
		hd = mp.op('hands')
		st = {'tries': 0, 'n0': hd.totalCooks if hd is not None else 0}
		run("args[0](args[1])", _kick_camera, st, delayFrames=60, delayRef=parent.Xmas)
	else:
		wb.par.Active = False
		S['hand_on'] = False
		S['absent_t'] = 999.0
		S['mode'] = 0
	return True


def _kick_camera(st):
	import json
	if not iop.Ctrl.par.Handcontrol.eval():
		return
	mp = op('MediaPipe')
	hd = mp.op('hands')
	n = hd.totalCooks if hd is not None else 0
	if n - st['n0'] > 20:              # 识别结果在持续送来：已经开始了
		return
	try:
		mp.op('websocket1').sendText(json.dumps({'Webcam': mp.par.Webcam.eval()}))
	except Exception:
		pass
	st['tries'] += 1
	st['n0'] = n
	if st['tries'] < 30:
		run("args[0](args[1])", _kick_camera, st, delayFrames=120, delayRef=parent.Xmas)


WD = {'n': None, 't': 0.0, 'restart': -999.0, 'count': 0}
WD_STALL = 5.0        # 识别结果停住这么久（秒）就重启摄像头
WD_GAP = 20.0         # 两次重启至少隔这么久


def _watchdog(now, mp):
	"""看门狗（M5）：手势开着、插件也开着，但识别结果（MediaPipe/hands）超过 5 秒没有更新——
	插件卡住了（实测出现过：画面停住、再也认不到手）。自动关掉再打开一次摄像头。
	没有手时插件也会每秒送来约 30 次空结果，所以「没更新」一定是卡住，不是没手。"""
	if mp is None or not iop.Ctrl.par.Handcontrol.eval():
		WD['n'] = None
		return
	wb = mp.op('webBrowser1')
	hd = mp.op('hands')
	if wb is None or hd is None or not wb.par.Active.eval():
		WD['n'] = None
		return
	n = hd.totalCooks
	if n != WD['n'] or now < WD['t']:
		WD['n'] = n
		WD['t'] = now
		return
	if now - WD['t'] > WD_STALL and now - WD['restart'] > WD_GAP:
		WD['restart'] = now
		WD['t'] = now
		WD['count'] += 1
		SetCamera(False)
		run("args[0](True)", SetCamera, delayFrames=45, delayRef=parent.Xmas)


def CameraOn():
	mp = op('MediaPipe')
	wb = mp.op('webBrowser1') if mp is not None else None
	return bool(wb is not None and wb.par.Active.eval())


def HandActive():
	"""手正在控制（在画面里，或刚离开还在保持期）→ 空格暂时失效。"""
	return iop.Ctrl.par.Handcontrol.eval() and S['mode'] in (1, 2)


def KeySpace():
	"""空格：手在控制时忽略；否则在聚 / 散之间切换（回树途中按也立即生效）。"""
	if HandActive():
		return False
	ctrl = iop.Ctrl
	S['mode'] = 0
	ctrl.par.Gather = 0.0 if ctrl.par.Gather.eval() >= 0.5 else 1.0
	return True


def CalStart():
	S['cal'] = {'phase': 0, 't0': None, 'fist': [], 'open': []}
	return 'calibration started'


def _pct(v, p):
	s = sorted(v)
	if not s:
		return None
	k = min(max(int(round(p * (len(s) - 1))), 0), len(s) - 1)
	return s[k]


def _cal_step(now, present, o_raw):
	c = S['cal']
	if c is None:
		return 0
	if c['t0'] is None:
		c['t0'] = now
	name, dur = CAL_PHASES[c['phase']]
	el = now - c['t0']
	left = max(dur - el, 0.0)
	if name == 'ready_fist':
		_set_prompt('标定 1/2：请握拳，保持不动\n%d 秒后开始记录' % math.ceil(left))
	elif name == 'fist':
		_set_prompt('握拳……保持\n%.0f' % math.ceil(left) + (' 秒' if present else ' 秒（没看到手！）'))
		if present and o_raw is not None:
			c['fist'].append(o_raw)
	elif name == 'ready_open':
		_set_prompt('标定 2/2：请把手完全张开，保持不动\n%d 秒后开始记录' % math.ceil(left))
	elif name == 'open':
		_set_prompt('张开……保持\n%.0f' % math.ceil(left) + (' 秒' if present else ' 秒（没看到手！）'))
		if present and o_raw is not None:
			c['open'].append(o_raw)
	elif name == 'done':
		if 'result' not in c:
			c['result'] = _cal_finish(c)
		_set_prompt(c['result'])
	if el >= dur:
		c['phase'] += 1
		c['t0'] = now
		if c['phase'] >= len(CAL_PHASES):
			S['cal'] = None
			_set_prompt('')
			return 0
	return c['phase'] + 1


def _cal_finish(c):
	ctrl = iop.Ctrl
	f, o = c['fist'], c['open']
	CAL_LAST.clear()
	CAL_LAST.update({'fist_n': len(f), 'open_n': len(o)})
	if len(f) < 10 or len(o) < 10:
		CAL_LAST['ok'] = False
		return '标定失败：有一段没看到手\n（握拳 %d 个样本，张开 %d 个）\n请重新按 Calibrate' % (len(f), len(o))
	fm, om = _pct(f, 0.5), _pct(o, 0.5)
	CAL_LAST.update({'ok': fm < om - 0.2,
		'fist': (min(f), _pct(f, 0.1), fm, _pct(f, 0.9), max(f)),
		'open': (min(o), _pct(o, 0.1), om, _pct(o, 0.9), max(o))})
	if not CAL_LAST['ok']:
		return '标定失败：握拳和张开分不开\n（握拳 %.2f，张开 %.2f）\n请重新按 Calibrate' % (fm, om)
	ctrl.par.Handfist = round(fm, 3)
	ctrl.par.Handopen = round(om, 3)
	return '标定完成\n握拳 %.2f（%.2f–%.2f）\n张开 %.2f（%.2f–%.2f）' % (fm, min(f), max(f), om, min(o), max(o))


def onSetupParameters(scriptOp):
	return


def onPulse(par):
	return


def onGetCookLevel(scriptOp):
	return CookLevel.ALWAYS


def onCook(scriptOp):
	X = parent.Xmas
	ctrl = iop.Ctrl
	now = X.time.seconds
	dt = 0.0 if S['prev_t'] is None else min(max(now - S['prev_t'], 0.0), 0.1)
	S['prev_t'] = now

	mp = op('MediaPipe')
	_watchdog(now, mp)
	aspect = mp.par.Resolutionw.eval() / max(mp.par.Resolutionh.eval(), 1.0) if mp is not None else 16.0 / 9.0
	pts, scores = _read_hand()
	present = pts is not None
	S['present'] = present
	S['scores'] = scores
	o_raw = None

	fist_v = ctrl.par.Handfist.eval()
	open_v = ctrl.par.Handopen.eval()
	span = max(open_v - fist_v, 0.05)
	dz = min(max(ctrl.par.Handdeadzone.eval(), 0.0), 0.45)

	if present:
		o_raw = Openness(pts, aspect)
		key = (round(pts[0][0], 6), round(pts[0][1], 6), round(pts[9][0], 6), round(pts[9][1], 6), round(pts[12][1], 6))
		if o_raw is not None and key != S['key']:
			# 新数据：One Euro 滤波（在归一化张开度上做）
			S['key'] = key
			n_raw = (o_raw - fist_v) / span
			te = 1.0 / 30.0 if S['last_sample_t'] is None else min(max(now - S['last_sample_t'], 1.0 / 120.0), 0.25)
			S['last_sample_t'] = now
			S['open_raw'] = o_raw
			if S['n_f'] is None:
				S['n_f'] = n_raw
				S['dn_f'] = 0.0
			else:
				dn = (n_raw - S['n_f']) / te
				S['dn_f'] += _alpha(EURO_DCUT, te) * (dn - S['dn_f'])
				cut = EURO_MINCUT + EURO_BETA * abs(S['dn_f'])
				S['n_f'] += _alpha(cut, te) * (n_raw - S['n_f'])
			# 回差：超出 ±BAND 才跟着动
			if S['n_b'] is None:
				S['n_b'] = S['n_f']
			elif S['n_f'] > S['n_b'] + BAND:
				S['n_b'] = S['n_f'] - BAND
			elif S['n_f'] < S['n_b'] - BAND:
				S['n_b'] = S['n_f'] + BAND
			S['open_f'] = fist_v + S['n_f'] * span
			t = min(max((S['n_b'] - dz) / max(1.0 - 2.0 * dz, 1e-3), 0.0), 1.0)
			S['target_hand'] = 1.0 - t
		S['hx'] = pts[9][0]
		m = min(max((S['hx'] - 0.5) / 0.35, -1.0), 1.0)
		S['orbit_tgt'] = m * ctrl.par.Orbitmax.eval()
	else:
		S['key'] = None

	# ---- 有没有手（去抖）----
	#   有手时：连续丢失超过 DROP_GRACE（0.5 秒）才算离开；离开计时从丢失那一刻算起
	#   没手时：连续检测到 BACK_CONFIRM（0.3 秒）才算回来；一闪而过的检测不重置保持计时
	S['present_t'] = S['present_t'] + dt if present else 0.0
	if S['hand_on']:
		if present:
			S['absent_t'] = 0.0
		else:
			S['absent_t'] += dt
			if S['absent_t'] > DROP_GRACE:
				S['hand_on'] = False
				S['n_f'] = None          # 真正离开后，再出现时滤波器从新值开始
				S['n_b'] = None
				S['last_sample_t'] = None
	else:
		if present and S['present_t'] >= BACK_CONFIRM:
			S['hand_on'] = True
			S['absent_t'] = 0.0
		else:
			S['absent_t'] += dt
	hand_on = S['hand_on']

	cal = _cal_step(now, present, o_raw)

	# ---- 优先级 ----
	g_now = S['g']
	mode = S['mode']
	if not ctrl.par.Handcontrol.eval():
		mode = 0
		S['lost'] = 0.0
	elif hand_on:
		mode = 1
		S['lost'] = 0.0
	elif mode in (1, 2):
		S['lost'] = S['absent_t']
		if S['lost'] < ctrl.par.Handholdtime.eval():
			mode = 2
		else:
			mode = 3
			# 超时：慢慢回到树。Gather 参数延后一帧再改（不在自己的 cook 里改自己读的参数）
			run("iop.Ctrl.par.Gather = 1.0", delayFrames=1, delayRef=X)
	elif mode == 3:
		if g_now >= 0.999:
			mode = 0                          # 到树了；按空格时 KeySpace() 会直接把 mode 置 0
	S['mode'] = mode

	if mode in (1, 2):
		target = S['target_hand']
	elif mode == 3:
		target = 1.0
	else:
		target = ctrl.par.Gather.eval()
	target = min(max(target, 0.0), 1.0)

	if target > g_now + 1e-4:
		S['dir'] = 1.0
	elif target < g_now - 1e-4:
		S['dir'] = 0.0

	# ---- g：限速跟随目标（聚拢最快 2.5 秒走完全程，散开 1.8 秒；回树时 4 秒），再柔化两端 ----
	up = 1.0 / (4.0 if mode == 3 else 2.5)
	down = 1.0 / 1.8
	S['g_rl'] += min(max(target - S['g_rl'], -down * dt), up * dt)
	if dt > 0:
		S['g'] += (S['g_rl'] - S['g']) * (1.0 - math.exp(-dt / G_SOFT))
		S['dir_s'] += (S['dir'] - S['dir_s']) * (1.0 - math.exp(-dt / DIR_TAU))
	if abs(S['g'] - S['g_rl']) < 1e-4:
		S['g'] = S['g_rl']
	S['target'] = target

	# ---- 相机环绕偏移 ----
	if mode == 1:
		tgt, tau = S['orbit_tgt'], ORBIT_TAU_HAND
	elif mode == 2:
		tgt, tau = S['orbit'], ORBIT_TAU_HAND
	else:
		tgt, tau = 0.0, ORBIT_TAU_BACK
	if dt > 0:
		S['orbit'] += (tgt - S['orbit']) * (1.0 - math.exp(-dt / tau))

	scriptOp.clear()
	scriptOp.numSamples = 1
	vals = (('g', S['g']), ('dir', S['dir_s']), ('target', target), ('mode', float(mode)), ('present', 1.0 if hand_on else 0.0),
	        ('raw_present', 1.0 if present else 0.0),
	        ('open_raw', S['open_raw'] if present else 0.0), ('open', S['open_f'] if present else 0.0),
	        ('n', S['n_b'] if (present and S['n_b'] is not None) else -1.0),
	        ('target_hand', S['target_hand']), ('orbit', S['orbit']), ('lost', S['lost']), ('hx', S['hx']),
	        ('fist_score', scores[0]), ('palm_score', scores[1]), ('cal', float(cal)))
	for name, v in vals:
		c = scriptOp.appendChan(name)
		c[0] = v
	return
