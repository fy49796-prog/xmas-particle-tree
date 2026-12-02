# xmas · 空格键：在聚（Gather = 1）和散（Gather = 0）之间切换
# Gather 是聚合度的目标值；hand/script_hand 负责限速跟随（聚拢最快 2.5 秒，散开 1.8 秒）。
# 手在画面里（或刚离开、还在 3 秒保持期）时由手控制，空格暂时失效（M4）。
# 手动拖 control 上的 Gather 参数同样有效（会按同样的速度过渡过去）。
# 只认不带修饰键的空格，按下时触发一次。


def onKey(dat, keyInfo):
	if not keyInfo.state:
		return
	if keyInfo.key != 'space' and keyInfo.character != ' ':
		return
	if keyInfo.alt or keyInfo.ctrl or keyInfo.shift or keyInfo.cmd:
		return
	cb = parent.Xmas.op('hand/script_hand_callbacks')
	if cb is not None:
		cb.module.KeySpace()
	else:
		ctrl = iop.Ctrl
		ctrl.par.Gather = 0.0 if ctrl.par.Gather.eval() >= 0.5 else 1.0
	return


def onShortcut(dat, shortcutName, time):
	return
