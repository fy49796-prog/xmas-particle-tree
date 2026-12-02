#!/bin/bash
# xmas · 录制后的转码：ProRes .mov → H.264 .mp4，再数两边的帧数，结果写成一行 JSON
# 用法：encode_h264.sh 输入.mov 输出.mp4 结果.json
# 由 record/record（TD 里）在停止录制后调用，跑在后台，不卡 TD。
# TD 是 Intel 版（Rosetta），ffmpeg 是 Apple 芯片版：用 arch -arm64 明确按原生方式启动。

in="$1"; out="$2"; res="$3"
FF=/opt/homebrew/bin/ffmpeg
FP=/opt/homebrew/bin/ffprobe
A="/usr/bin/arch -arm64"

$A $FF -y -nostdin -loglevel error -i "$in" \
	-c:v libx264 -preset slow -crf 17 -pix_fmt yuv420p -profile:v high \
	-movflags +faststart -an "$out" 2> "$res.err"
rc=$?

count() {
	$A $FP -v error -select_streams v:0 -count_packets \
		-show_entries stream=nb_read_packets -of csv=p=0 "$1" 2>/dev/null | head -n 1
}
nin=$(count "$in")
nout=$(count "$out")
dur=$($A $FP -v error -show_entries format=duration -of csv=p=0 "$out" 2>/dev/null | head -n 1)
fps=$($A $FP -v error -select_streams v:0 -show_entries stream=r_frame_rate -of csv=p=0 "$in" 2>/dev/null | head -n 1)

printf '{"rc": %d, "in_frames": %s, "out_frames": %s, "duration": "%s", "rate": "%s"}\n' \
	"$rc" "${nin:-0}" "${nout:-0}" "${dur:-0}" "${fps:-?}" > "$res"
