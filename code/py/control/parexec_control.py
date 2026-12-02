# xmas · control 参数事件
# Calibrate（脉冲）→ hand/script_hand 开始标定：握拳 3 秒 → 张开 3 秒（小窗里有中文提示和倒计时）
# Handcontrol（开关）→ 同时开 / 关摄像头（关掉时插件停止，摄像头释放）
# Record（脉冲）→ 开始录制（倒数 3 秒）/ 停止录制（停止后自动转 H.264，见 record/record）
# Recclean（脉冲）→ 录纯净版（非实时，按时间表自动聚散，约 25 秒）
# Perform（脉冲）→ 进入 Perform 模式（全屏，Esc 退出，见 present/perform）


def _hand():
	return parent.Xmas.op('hand/script_hand_callbacks')


def onPulse(par):
	if par.name == 'Calibrate':
		cb = _hand()
		if cb is not None:
			cb.module.CalStart()
	elif par.name == 'Record':
		rec = parent.Xmas.op('record/record')
		if rec is not None:
			rec.module.Toggle()
	elif par.name == 'Recclean':
		rec = parent.Xmas.op('record/record')
		if rec is not None:
			rec.module.RecordClean()
	elif par.name == 'Perform':
		pf = parent.Xmas.op('present/perform')
		if pf is not None:
			pf.module.Enter()
	return


def onValueChange(par, prev):
	if par.name == 'Handcontrol':
		cb = _hand()
		if cb is not None:
			cb.module.SetCamera(bool(par.eval()))
	return


def onValuesChanged(changes):
	return


def onExpressionChange(par, val, prev):
	return


def onExportChange(par, val, prev):
	return


def onEnableChange(par, val, prev):
	return


def onModeChange(par, val, prev):
	return
