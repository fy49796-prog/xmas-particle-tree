# xmas · present/perform —— Perform 模式（全屏展示）
#
# 进入：control 的 Perform 按钮；工程打开时也会自动进入（control/exec_start → Startup()）
# 退出：Esc（窗口自带的 Close on Escape，加上 present/keyboard_perform 的监听，两道保险）
#
# Perform 窗口 = present/window_perform：铺满 control 上 Display 指定的显示器，无边框，隐藏鼠标，
#   显示 present/stage；stage 的背景是 present/null_display（成片画面 + 录制提示），
#   1920×1080 的画面等比放进屏幕，屏幕比例不是 16:9 时上下或左右留黑边。
# TD 的 Perform 模式默认打开 /perform 这个窗口；这里只改工程设置 project.performWindowPath，
#   让它改开 xmas 里自己的窗口，/perform 节点本身不动。
#
# Perform 窗口里的按键（present/keyboard_perform，只在 Perform 窗口里生效）：
#   Esc 退出    空格 聚 / 散（没有手的时候）    R 开始 / 停止录制    D 骨架小窗开 / 关
#   H 手势控制开 / 关（关掉时摄像头也停）

WINDOW = 'window_perform'


def _win():
	return parent.Present.op(WINDOW)


def Enter():
	w = _win()
	if w is None:
		return False
	if project.performWindowPath != w.path:
		project.performWindowPath = w.path
	ui.performMode = True
	return True


def Exit():
	ui.performMode = False
	return True


def Active():
	return bool(ui.performMode)


def Startup():
	"""工程打开时：树形态、手势开、骨架小窗关，然后进入 Perform 模式。
	进入要晚几帧做：开工程的那一刻窗口系统还没准备好。"""
	ctrl = iop.Ctrl
	ctrl.par.Debugview = False
	if not ctrl.par.Handcontrol.eval():
		ctrl.par.Handcontrol = True          # parexec_control 会顺带打开摄像头
	else:
		hand = parent.Xmas.op('hand/script_hand_callbacks')
		if hand is not None:
			hand.module.SetCamera(True)      # 已经开着：只在识别迟迟不开始时补发摄像头消息
	if ctrl.par.Performonstart.eval():
		run("args[0]()", Enter, delayFrames=30, delayRef=parent.Xmas)
	return


def OnKey(key):
	ctrl = iop.Ctrl
	if key == 'esc':
		Exit()
	elif key == 'r':
		rec = parent.Xmas.op('record/record')
		if rec is not None:
			rec.module.Toggle()
	elif key == 'd':
		ctrl.par.Debugview = not ctrl.par.Debugview.eval()
	elif key == 'h':
		ctrl.par.Handcontrol = not ctrl.par.Handcontrol.eval()
	return
