"""
xmas · hand/script_skel —— 骨架小窗用：手的 21 个关键点，已换算到「跟随手的取景框」里
输出 3 个通道、21 个样本：
  x, y —— 关键点在小窗骨架区里的位置（0–1，y 向上）。取景框跟着手走、按手的大小自动放大，
          手始终在小窗中间、占小窗高度的约 70%（M5）
  v    —— 1 = 有手
取景框（中心、大小）用 0.3 秒的指数平滑跟随，手不会在小窗里抖；手离开后框停在原地，
重新出现（离开超过 0.5 秒）时直接对准新位置，不从旧位置飞过来。
只有小窗显示时才会被拉动（CookLevel.WHEN_USED），平时不花时间。
"""
import math

JOINTS = ('wrist', 'thumb_cmc', 'thumb_mcp', 'thumb_ip', 'thumb_tip',
          'index_finger_mcp', 'index_finger_pip', 'index_finger_dip', 'index_finger_tip',
          'middle_finger_mcp', 'middle_finger_pip', 'middle_finger_dip', 'middle_finger_tip',
          'ring_finger_mcp', 'ring_finger_pip', 'ring_finger_dip', 'ring_finger_tip',
          'pinky_mcp', 'pinky_pip', 'pinky_dip', 'pinky_tip')

ASPECT = 16.0 / 9.0      # 摄像头画面和骨架区都是 16:9
FILL = 0.70              # 手占取景框的比例
V_MIN, V_MAX = 0.28, 1.0 # 取景框高度（占摄像头画面高度）：最多放大约 3.6 倍，最少不放大
TAU = 0.30               # 跟随的平滑时间（秒）
SNAP_GAP = 0.5           # 手离开超过这么久，再出现时直接对准

V = {'cx': 0.5 * ASPECT, 'cy': 0.5, 'h': 1.0, 'prev_t': None, 'last_seen': -999.0}


def onSetupParameters(scriptOp):
	return


def onPulse(par):
	return


def onGetCookLevel(scriptOp):
	return CookLevel.WHEN_USED


def _read():
	ht = op('hand_tracking')
	hp = ht.op('helpers')
	act = hp['h1:hand_active'] if hp is not None else None
	if act is None or act[0] < 0.5:
		return None
	nd = ht.op('normalized_data')
	pts = []
	for j in JOINTS:
		x = nd['h1:%s:x' % j]
		y = nd['h1:%s:y' % j]
		if x is None or y is None:
			return None
		pts.append((x[0], y[0]))
	return pts


def onCook(scriptOp):
	now = parent.Xmas.time.seconds
	dt = 0.0 if V['prev_t'] is None else min(max(now - V['prev_t'], 0.0), 0.1)
	V['prev_t'] = now

	pts = _read()
	if pts is not None:
		xs = [p[0] * ASPECT for p in pts]
		ys = [p[1] for p in pts]
		cx = 0.5 * (min(xs) + max(xs))
		cy = 0.5 * (min(ys) + max(ys))
		size = max(max(ys) - min(ys), (max(xs) - min(xs)) / ASPECT)
		h = min(max(size / FILL, V_MIN), V_MAX)
		if now - V['last_seen'] > SNAP_GAP:
			V['cx'], V['cy'], V['h'] = cx, cy, h
		else:
			a = 1.0 - math.exp(-dt / TAU)
			V['cx'] += a * (cx - V['cx'])
			V['cy'] += a * (cy - V['cy'])
			V['h'] += a * (h - V['h'])
		V['last_seen'] = now

	scriptOp.clear()
	scriptOp.numSamples = 21
	ox = scriptOp.appendChan('x')
	oy = scriptOp.appendChan('y')
	ov = scriptOp.appendChan('v')
	h = max(V['h'], 1e-3)
	for i in range(21):
		if pts is None:
			ox[i], oy[i], ov[i] = 0.5, 0.5, 0.0
		else:
			ox[i] = (pts[i][0] * ASPECT - V['cx']) / (h * ASPECT) + 0.5
			oy[i] = (pts[i][1] - V['cy']) / h + 0.5
			ov[i] = 1.0
	return
