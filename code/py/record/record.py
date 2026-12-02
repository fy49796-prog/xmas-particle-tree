# xmas · record/record —— 录制
#
# Record 按钮（control）或 Perform 窗口里的 R 键：
#   第一次按：倒数 3 秒（数字只显示在 Perform 窗口 / present/null_display 上，不会录进去），然后开始录
#   录制中再按：停止；倒数中再按：取消
# 录的是 xmas/null_out（成片画面；骨架小窗打开时也在里面）。
# 这台 Mac 上 Movie File Out 录不了 H.264，所以先录 ProRes（.mov），停止后自动在后台调用 ffmpeg
#   转成 H.264（libx264，CRF 17，yuv420p，faststart），存到 xmas/成片/xmas_年月日_时分秒.mp4。
#   转完核对帧数：.mp4 和 .mov 帧数一致才删掉 ProRes 母版，不一致就留着。
# 丢帧检查（每次录完自动做）：
#   编码丢的 = 送给 Movie File Out 的帧数 + 卡顿跳过的帧数 − .mov 里实际的帧数
#     （TD 跳帧时 Movie File Out 会用重复帧补齐时长，所以跳过的帧在文件里是重复帧，不是少帧）
#   卡顿跳过的 = 录制中 xmas 时钟一次走了不止 1 帧的次数（TD 跳过了帧，画面会顿一下）
#   丢帧 = 两者之和；另外记下按墙上时钟算的「应有帧数」和 TD 自己的掉帧计数（perform_stats）作参考。
#   每次的结果追加到 xmas/成片/录制记录.txt，也显示在 control 的 Recstatus 上。
# 设置（control 的 Record 页）：Reccodec = ProRes 422 / ProRes LT；Recfps = 60 / 30
#   30 fps 是隔一帧写一帧（TD 还是 60 帧在跑）。
#
# 纯净版（control 的 Recclean 按钮）：非实时录制，每一帧都算完才往下走，保证一帧不丢。
#   自动关掉手势（摄像头停）和骨架小窗，从完整的树开始，按时间表模拟按空格：
#   4.5 秒散开 → 12 秒聚拢（顶星亮、呼吸）→ 23.5 秒停止；结束后恢复实时和原来的手势 / 小窗设置。

import os
import time
import json
import datetime
import subprocess

FPS_TD = 60.0
CLEAN_EVENTS = (4.5, 12.0)       # 纯净版：第几秒「按空格」（散开、聚拢）
CLEAN_STOP = 23.5                # 纯净版：第几秒停止
# 时间线：0–4.5 树 → 4.5 散开（约 2.3 秒散完）→ 星尘停留约 5 秒 → 12.0 聚拢（约 2.5 秒到位）
#   → 约 14.8 顶星亮起 → 呼吸约 7 秒 → 23.5 停

R = {'state': 'idle', 't_cd': 0.0, 'cd_last': None, 'frames': 0, 'written': 0, 't0': 0.0,
     'mov': None, 'mp4': None, 'ts': None, 'drop0': 0.0, 'sec_last': None,
     'jobs': [], 'msg_until': 0.0, 'clean': None, 'last': None, 'fps': 60, 'codec': 'prores422'}


def _ctrl():
	return iop.Ctrl


def _movie():
	return parent.Rec.op('movie_rec')


def _exec():
	return parent.Rec.op('exec_record')


def _outdir():
	d = os.path.join(project.folder, '成片')
	os.makedirs(d, exist_ok=True)
	return d


def _status(s):
	try:
		if _ctrl().par.Recstatus.eval() != s:
			_ctrl().par.Recstatus = s
	except Exception:
		pass


def _hud(big=None, small=None):
	"""Perform 窗口上的提示：big = 屏幕中间的大字（倒数），small = 右上角的小字（REC / 转码 / 已保存）。"""
	pr = parent.Xmas.op('present')
	if pr is None:
		return
	tc, ts, sw = pr.op('text_count'), pr.op('text_status'), pr.op('switch_display')
	if big is not None and tc.par.text.eval() != big:
		tc.par.text = big
	if small is not None and ts.par.text.eval() != small:
		ts.par.text = small
	on = 1 if (tc.par.text.eval() or ts.par.text.eval()) else 0
	if sw.par.index.eval() != on:
		sw.par.index = on


def _dropped():
	try:
		return float(parent.Xmas.op('control/perform_stats')['dropped_frames'].eval())
	except Exception:
		return 0.0


def _set_active(on):
	e = _exec()
	if e is not None and bool(e.par.active.eval()) != bool(on):
		e.par.active = bool(on)


def State():
	return R['state']


def Toggle():
	s = R['state']
	if s == 'idle':
		R['state'] = 'countdown'
		R['t_cd'] = time.perf_counter()
		R['cd_last'] = 3
		_prepare()                         # 倒数时就把文件打开（暂停状态），开始那一刻不丢帧
		_hud(big='3')
		_status('倒数 3')
		_set_active(True)
	elif s == 'countdown':
		R['state'] = 'idle'
		m = _movie()
		m.par.record = False
		m.par.pause = False
		R['cancelled'] = R['mov']
		run("args[0](args[1])", _remove, R['mov'], delayFrames=30, delayRef=parent.Xmas)
		_hud(big='', small='')
		_status('已取消')
	elif s == 'recording':
		Stop()
	return R['state']


def _remove(path):
	try:
		os.remove(path)
	except Exception:
		pass


def _prepare():
	"""定好文件名、编码和帧率，打开 Movie File Out 的录制，但先暂停（不写帧）。"""
	ctrl = _ctrl()
	R['fps'] = 30 if str(ctrl.par.Recfps.eval()) == '30' else 60
	R['codec'] = str(ctrl.par.Reccodec.eval())
	R['ts'] = datetime.datetime.now().strftime('%Y%m%d_%H%M%S')
	d = _outdir()
	R['mov'] = os.path.join(d, 'xmas_%s_prores.mov' % R['ts'])
	R['mp4'] = os.path.join(d, 'xmas_%s.mp4' % R['ts'])
	m = _movie()
	m.par.file = R['mov']
	m.par.videocodectype = R['codec']
	m.par.fps = R['fps']
	m.par.pause = True
	m.par.record = True
	m.cook(force=True)


def _begin(nonrt=False):
	if not _movie().par.record.eval():
		_prepare()
	R['frames'] = 0
	R['written'] = 0
	R['t0'] = time.perf_counter()
	R['t_first'] = None
	R['t_last'] = None
	R['prev_fr'] = None
	R['missed'] = 0
	R['warm'] = True
	R['drop0'] = _dropped()
	R['sec_last'] = None
	R['nonrt'] = nonrt
	R['state'] = 'recording'
	_hud(big='', small='' if nonrt else '● REC 00:00')
	_status('录制中')
	_set_active(True)


def Stop():
	"""停止录制。真正的暂停 / 关文件放到下一帧开头做（_finish_stop），
	这样不管是按钮、按键还是时间表在帧中间叫停，最后写的那一帧都有一整帧的时间写完（实测同一帧里暂停会丢掉它）。"""
	if R['state'] != 'recording':
		return
	R['state'] = 'stopping'
	_set_active(True)


def _finish_stop():
	m = _movie()
	m.par.pause = True                     # 先暂停，过几帧再关文件
	run("args[0]()", _close, delayFrames=3, delayRef=parent.Xmas)
	nonrt = R.get('nonrt', False)
	elapsed = time.perf_counter() - R['t0']
	if nonrt or R['t_first'] is None:
		expected = R['written']
	else:
		# 应有帧数：第一帧到最后一帧之间的真实时间 × 帧率 + 1
		expected = int(round((R['t_last'] - R['t_first']) * R['fps'])) + 1
	job = {'ts': R['ts'], 'mov': R['mov'], 'mp4': R['mp4'], 'json': R['mov'] + '.json',
	       'elapsed': elapsed, 'expected': expected, 'td_frames': R['frames'], 'written': R['written'],
	       'td_drops': _dropped() - R['drop0'], 'missed': R['missed'], 'fps': R['fps'], 'codec': R['codec'], 'nonrt': nonrt,
	       'start_at': time.perf_counter() + 1.0, 'proc': None}
	R['jobs'].append(job)
	R['state'] = 'idle'
	_hud(small='转码中…' if not nonrt else '')
	_status('转码中')
	if R['clean'] is not None:
		_clean_restore()


def _close():
	m = _movie()
	m.par.record = False
	m.par.pause = False


def _fmt(sec):
	sec = int(sec)
	return '%02d:%02d' % (sec // 60, sec % 60)


def Frame():
	"""每帧开头调用（record/exec_record，只在倒数 / 录制 / 转码时打开）。"""
	now = time.perf_counter()
	s = R['state']
	if s == 'stopping':
		_finish_stop()
		s = R['state']
	if s == 'countdown_clean' and now - R['t_prep'] >= 1.0:
		_begin(True)
		s = 'recording'
	if s == 'countdown':
		n = 3 - int(now - R['t_cd'])
		if n <= 0:
			_begin()
			s = 'recording'
		elif n != R['cd_last']:
			R['cd_last'] = n
			_hud(big=str(n))
			_status('倒数 %d' % n)
	if s == 'recording' and R.get('warm'):
		# 预热帧：Movie File Out 取消暂停后的第一帧不会写进文件（实测：每次都少开头这一帧），
		#   所以先空转一帧，从下一帧开始算
		R['warm'] = False
		m = _movie()
		m.par.pause = False
		m.cook(force=True)
		if R.get('nonrt'):
			# 非实时下帧与帧只隔几毫秒，取消暂停还没生效，下一帧也会丢（实测）；
			#   等 50 毫秒，和实时录制时的帧间隔一样充裕（反正非实时，不影响画面）
			time.sleep(0.05)
		s = 'warm'
	if s == 'recording':
		R['frames'] += 1
		# 实时录制的卡顿：TD 来不及时会跳帧（时间轴一次走 2 帧以上，画面会顿一下）。
		#   按 xmas 时钟的帧号算：相邻两次之间多走了几帧，就是跳过了几帧
		fr = parent.Xmas.time.frame
		if not R.get('nonrt') and R['prev_fr'] is not None:
			R['missed'] += max(int(round(fr - R['prev_fr'])) - 1, 0)
		R['prev_fr'] = fr
		m = _movie()
		write = True
		if R['fps'] == 30:
			write = (R['frames'] % 2 == 1)
		if bool(m.par.pause.eval()) == write:
			m.par.pause = not write
		if write:
			R['written'] += 1
			if R['t_first'] is None:
				R['t_first'] = now
				R['f_first'] = parent.Xmas.time.frame
			R['t_last'] = now
			R['f_last'] = parent.Xmas.time.frame
		m.cook(force=True)
		if R.get('nonrt'):
			t = R['frames'] / FPS_TD
			_clean_step(t)
		else:
			sec = int(now - R['t0'])
			if sec != R['sec_last']:
				R['sec_last'] = sec
				_hud(small='● REC ' + _fmt(sec))
	_poll_jobs(now)
	if R['msg_until'] and now > R['msg_until'] and R['state'] == 'idle':
		R['msg_until'] = 0.0
		_hud(big='', small='')
	if R['state'] == 'idle' and not R['jobs'] and not R['msg_until']:
		_set_active(False)


def _poll_jobs(now):
	for j in list(R['jobs']):
		if j['proc'] is None:
			if now >= j['start_at']:
				sh = os.path.join(project.folder, 'code', 'sh', 'encode_h264.sh')
				j['proc'] = subprocess.Popen(['/usr/bin/nice', '-n', '10', '/bin/bash', sh, j['mov'], j['mp4'], j['json']],
				                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
				                             stderr=subprocess.DEVNULL, start_new_session=True)
			continue
		if j['proc'].poll() is None:
			continue
		R['jobs'].remove(j)
		_finish(j)


def _finish(j):
	res = {}
	try:
		with open(j['json'], encoding='utf-8') as f:
			res = json.load(f)
	except Exception as e:
		res = {'rc': -1, 'error': str(e)}
	nin = int(res.get('in_frames') or 0)
	nout = int(res.get('out_frames') or 0)
	ok = res.get('rc') == 0 and nin > 0 and nout == nin
	# TD 卡顿跳帧时，Movie File Out 会用重复帧补齐时长（实测：跳 3 帧 → 文件里同一帧重复 3 次），
	#   所以文件帧数 = 送去的 + 跳过的；少于这个数才是编码器丢的
	missed = j.get('missed', 0) if j['fps'] == 60 else int(round(j.get('missed', 0) / 2.0))
	lost = max(j['written'] + missed - nin, 0)   # 编码丢的
	drop = lost + missed                          # 丢帧 = 编码丢的 + TD 卡顿跳过的（画面在那里顿一下）
	extra = max(nin - j['written'] - missed, 0)
	name = os.path.basename(j['mp4'])
	r = {'file': j['mp4'], 'ok': ok, 'mov_frames': nin, 'mp4_frames': nout, 'expected': j['expected'],
	     'written': j['written'], 'lost': lost, 'missed': missed, 'dropped': drop, 'extra': extra, 'td_drops': int(j['td_drops']), 'seconds': round(nin / float(j['fps']), 2),
	     'elapsed': round(j['elapsed'], 2), 'fps': j['fps'], 'codec': j['codec'], 'nonrt': j['nonrt'],
	     'td_frames': j['td_frames']}
	R['last'] = r
	if ok:
		for p in (j['mov'], j['json'], j['json'] + '.err'):
			try:
				os.remove(p)
			except Exception:
				pass
	line = '%s  %s  %s %dfps %s  时长 %.2fs  帧 %d（送去 %d，按时钟应有 %d）  丢帧 %d（编码丢 %d + 卡顿跳过 %d，跳过的用重复帧补齐）  TD掉帧计数 %d  %s\n' % (
		j['ts'], name, 'ProRes LT' if j['codec'] == 'prores422lt' else 'ProRes 422', j['fps'],
		'非实时' if j['nonrt'] else '实时', r['seconds'], nin, j['written'], j['expected'], drop, lost, missed,
		r['td_drops'], '转码完成' if ok else '转码失败（ProRes 母版保留）')
	try:
		with open(os.path.join(_outdir(), '录制记录.txt'), 'a', encoding='utf-8') as f:
			f.write(line)
	except Exception:
		pass
	if ok:
		msg = '已保存 %s · 丢帧 %d' % (name, drop)
	else:
		msg = '转码失败，母版保留：%s' % os.path.basename(j['mov'])
	_status(msg)
	if R['state'] == 'idle':
		_hud(small=msg)
		R['msg_until'] = time.perf_counter() + 6.0
	return r


def Last():
	return R['last']


# ---------------- 纯净版（非实时 + 按时间表模拟空格） ----------------

def RecordClean():
	if R['state'] != 'idle':
		return False
	ctrl = _ctrl()
	hand = parent.Xmas.op('hand/script_hand_callbacks')
	R['clean'] = {'hand': bool(ctrl.par.Handcontrol.eval()), 'debug': bool(ctrl.par.Debugview.eval()),
	              'next': 0, 'realtime': bool(project.realTime)}
	ctrl.par.Debugview = False
	if ctrl.par.Handcontrol.eval():
		ctrl.par.Handcontrol = False          # 摄像头一起停，手不会干扰
	ctrl.par.Gather = 1.0
	if hand is not None:
		hand.module.ResetTo(1.0)
	project.realTime = False
	_prepare()
	# 文件打开后要等编码器就绪再写（实测：非实时下只隔 10 帧≈50 毫秒就写，开头会少帧），按真实时间等 1 秒
	R['t_prep'] = time.perf_counter()
	R['state'] = 'countdown_clean'
	_status('纯净版录制中（非实时）')
	_set_active(True)
	return True


def _clean_step(t):
	c = R['clean']
	if c is None:
		return
	if c['next'] < len(CLEAN_EVENTS) and t >= CLEAN_EVENTS[c['next']]:
		c['next'] += 1
		hand = parent.Xmas.op('hand/script_hand_callbacks')
		if hand is not None:
			hand.module.KeySpace()
	if t >= CLEAN_STOP:
		Stop()


def _clean_restore():
	c = R['clean']
	R['clean'] = None
	project.realTime = c['realtime'] if c is not None else True
	if c is None:
		return
	ctrl = _ctrl()
	ctrl.par.Debugview = c['debug']
	if c['hand'] and not ctrl.par.Handcontrol.eval():
		ctrl.par.Handcontrol = True
