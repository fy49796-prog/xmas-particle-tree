# xmas · 开销统计（每帧 CPU / GPU 毫秒），分两份：
#   xmas 自身：/project1/xmas 里除 MediaPipe 插件以外的所有算子
#   MediaPipe：hand/MediaPipe 和 hand/hand_tracking 里的算子（插件在 TD 这边的开销；
#              网页里的识别跑在单独的 Web Render 进程，不在这里）
# 把「上次采样之后」真正 cook 过的 cpuCookTime / gpuCookTime 加起来。
# 用 totalCooks 的增量判断是否 cook 过——不依赖任何时钟（外部时间线暂停时 absTime 会停，
# cookedThisFrame / cookedPreviousFrame 也会跟着失真）。每帧采样一次 = 上一帧的开销。
# 监测用的节点本身（perform_stats、const_cost、merge_perf、null_perf、本模块）不算在内。
# 注意：这台 Mac 上 TOP 的 gpuCookTime 归属不准（渲染的 GPU 时间会算到下游第一个读它的节点），
#       GPU 数字只作参考；可靠的 GPU 估计用「整条链每帧多算几遍、看帧时间」的加负载测法。

SKIP = ('perform_stats', 'const_cost', 'merge_perf', 'null_perf', 'cost', 'info_xmas')
MP_PATHS = ('/project1/xmas/hand/MediaPipe', '/project1/xmas/hand/hand_tracking')

_cache = {'frame': None, 'cpu': 0.0, 'gpu': 0.0, 'mcpu': 0.0, 'mgpu': 0.0, 'ops': None, 'mops': None,
          'opsframe': -1, 'all': None, 'snap': None}
_prev = {}          # 算子路径 → 上次采样时的 totalCooks

# 插件里有几百个算子，每帧都遍历一遍要十几毫秒（Rosetta 下的 Python 很慢）。
# 所以只跟踪「活跃」的算子：每 300 帧全量扫一次，记下各自的 totalCooks；
# 20 帧后再看一次，这期间 cook 过的才放进每帧统计的名单。
RESCAN, SETTLE = 1800, 20      # 全量扫一次约 10 ms（只在有人看 null_perf 时发生），30 秒一次


def _Ops(frame):
	if _cache['all'] is None or frame - _cache['opsframe'] > RESCAN or frame < _cache['opsframe']:
		x = parent.Xmas
		allops = []
		for o in x.findChildren(depth=None):
			if o.name in SKIP:
				continue
			if o.type == 'annotate' or '/annotate' in o.path:
				continue
			if o.isCOMP:
				continue          # COMP 本身的时间不重复计（子节点已经算了）
			allops.append(o)
		_cache['all'] = allops
		_cache['snap'] = {o.path: o.totalCooks for o in allops}
		_cache['opsframe'] = frame
		if _cache['ops'] is None:          # 第一次：先用全量名单
			_cache['ops'] = [o for o in allops if not o.path.startswith(MP_PATHS)]
			_cache['mops'] = [o for o in allops if o.path.startswith(MP_PATHS)]
	elif _cache['snap'] is not None and frame - _cache['opsframe'] >= SETTLE:
		snap = _cache['snap']
		active = [o for o in _cache['all'] if o.valid and o.totalCooks != snap.get(o.path)]
		_cache['ops'] = [o for o in active if not o.path.startswith(MP_PATHS)]
		_cache['mops'] = [o for o in active if o.path.startswith(MP_PATHS)]
		_cache['snap'] = None
	return _cache['ops'], _cache['mops']


def _Sum(ops):
	cpu = 0.0
	gpu = 0.0
	for o in ops:
		try:
			tc = o.totalCooks
			last = _prev.get(o.path)
			_prev[o.path] = tc
			if last is not None and tc != last:
				cpu += o.cpuCookTime
				gpu += o.gpuCookTime
		except Exception:
			pass
	return cpu, gpu


def _Sample():
	frame = parent.Xmas.time.frame
	if _cache['frame'] == frame:
		return
	ops, mops = _Ops(frame)
	_cache['cpu'], _cache['gpu'] = _Sum(ops)
	_cache['mcpu'], _cache['mgpu'] = _Sum(mops)
	_cache['frame'] = frame


def Cpu():
	_Sample()
	return _cache['cpu']


def Gpu():
	_Sample()
	return _cache['gpu']


def MpCpu():
	_Sample()
	return _cache['mcpu']


def MpGpu():
	_Sample()
	return _cache['mgpu']
