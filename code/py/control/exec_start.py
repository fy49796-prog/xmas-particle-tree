# xmas · 打开工程时直接进入可展示状态（M5）
# onStart：
#   1. Gather 设为 1，并把 g 的限速跟随（hand/script_hand）直接复位到 1，一打开就是完整的树
#   2. 手势开（摄像头一起开）、骨架小窗关
#   3. control 的 Performonstart 开着时，约半秒后进入 Perform 模式（全屏，Esc 退出），见 present/perform


def ShowTree():
	ctrl = iop.Ctrl
	ctrl.par.Gather = 1.0
	cb = parent.Xmas.op('hand/script_hand_callbacks')
	if cb is not None:
		cb.module.ResetTo(1.0)
	return


def onStart():
	ShowTree()
	pf = parent.Xmas.op('present/perform')
	if pf is not None:
		pf.module.Startup()
	return


def onCreate():
	return


def onExit():
	return


def onFrameStart(frame):
	return


def onFrameEnd(frame):
	return


def onPlayStateChange(state):
	return


def onDeviceChange():
	return


def onProjectPreSave():
	return


def onProjectPostSave():
	return
