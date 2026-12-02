# xmas · record/exec_record —— 录制用的每帧钩子
# 只在倒数 / 录制 / 转码时打开（record/record 自己开关 Active），平时不占一点时间。


def onFrameStart(frame):
	parent.Rec.op('record').module.Frame()
	return


def onStart():
	return


def onCreate():
	return


def onExit():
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
