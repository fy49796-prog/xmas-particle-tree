# xmas · Perform 窗口里的按键（Keyboard In DAT 打开了 Perform Window Only，只在全屏窗口里生效）
# Esc 退出 Perform    R 录制开始 / 停止    D 骨架小窗开 / 关    H 手势控制开 / 关
# 空格由 control/keyboard_space 处理（编辑器和 Perform 里都能用）。
# 只认不带修饰键、按下的那一下。


def onKey(dat, keyInfo):
	if not keyInfo.state:
		return
	if keyInfo.alt or keyInfo.ctrl or keyInfo.cmd:
		return
	k = (keyInfo.key or '').lower()
	if k in ('esc', 'escape'):
		k = 'esc'
	elif (keyInfo.character or '').lower() in ('r', 'd', 'h'):
		k = keyInfo.character.lower()
	if k in ('esc', 'r', 'd', 'h'):
		parent.Present.op('perform').module.OnKey(k)
	return


def onShortcut(dat, shortcutName, time):
	return
