#!/bin/bash
# Claude 세션 상태를 메뉴바 앱(menubar/ClaudeInbox)에 알린다: 실행 중 / 안 본 답변 / 안 본 질문.
#   inbox.sh running   사용자가 입력을 보냄 → 실행 중 (UserPromptSubmit 훅)
#   inbox.sh tool      도구 하나가 끝남 → 실행 중 유지·복귀 (PostToolUse 훅. 질문에 답한 뒤 다시 실행 중으로 돌리는 용도)
#   inbox.sh done      답변이 끝남 (Stop 훅)
#   inbox.sh question  질문·승인 대기 (PreToolUse AskUserQuestion, Notification 훅)
#   inbox.sh idle      입력 대기로 돌아옴 → 실행 중 해제 (Notification idle_prompt 훅. Esc 로 멈추면 Stop 훅이 안 불리는 경우 대비)
#   inbox.sh clear     세션이 끝남 (SessionEnd 훅)
#   inbox.sh watch     감시 워커 (훅이 띄운다. 직접 부를 일 없음)
# 항목은 iTerm 탭(세션)마다 ~/.claude/hooks/state/inbox/ 에 둔다.
#   <iTerm 세션 id>.run   실행 중. 탭을 봐도 남는다
#   <iTerm 세션 id>.json  안 본 답변(done)·질문(question). 그 탭이 화면에 보이면 '확인한 것'으로 보고 지운다.
#                         답이 나올 때 이미 보고 있던 탭은 아예 기록하지 않는다.
# 질문·답변 내용은 민감할 수 있어 기록하지 않는다 (종류, 프로젝트 폴더 이름, 시각만).
dir="$HOME/.claude/hooks/state/inbox"
mode="$1"

# iTerm 이 맨 앞일 때, 지금 보이는 탭에 있는 세션 id 들 (맨 앞이 아니면 빈 값)
visible_ids() {
  lsappinfo info -only bundleid "$(lsappinfo front 2>/dev/null)" 2>/dev/null | grep -q 'com.googlecode.iterm2' || return 0
  osascript -e 'tell application "iTerm2" to get id of every session of current tab of current window' 2>/dev/null
}

if [ "$mode" = "watch" ]; then
  mkdir -p "$dir"
  pidfile="$dir/.watch.pid"
  old=$(cat "$pidfile" 2>/dev/null)
  [ -n "$old" ] && [ "$old" != "$$" ] && kill -0 "$old" 2>/dev/null && exit 0
  echo $$ > "$pidfile"
  n=0
  has() { compgen -G "$dir/*.$1" >/dev/null; }
  while has json || has run; do
    [ "$(cat "$pidfile" 2>/dev/null)" = "$$" ] || exit 0
    if ! pgrep -xq iTerm2; then rm -f "$dir"/*.json "$dir"/*.run; break; fi
    step=5   # 실행 중 표시만 있으면 느리게 돈다 (탭이 닫혔는지만 보면 되므로)
    if has json; then
      step=1
      vis=$(visible_ids)
      if [ -n "$vis" ]; then
        for f in "$dir"/*.json; do
          id=$(basename "$f" .json)
          case "$vis" in *"$id"*) rm -f "$f" ;; esac
        done
      fi
    fi
    # 1분마다: 닫힌 탭의 항목 정리
    n=$((n + step))
    if [ $n -ge 60 ]; then
      n=0
      all=$(osascript -e 'tell application "iTerm2" to get id of every session of every tab of every window' 2>/dev/null)
      if [ -n "$all" ]; then
        for f in "$dir"/*.json "$dir"/*.run; do
          [ -e "$f" ] || continue
          id=$(basename "${f%.*}")
          case "$all" in *"$id"*) ;; *) rm -f "$f" ;; esac
        done
      fi
    fi
    sleep $step
  done
  rm -f "$pidfile"
  exit 0
fi

# 무인 실행(훅 워커가 띄운 claude)이나 iTerm 밖 세션은 다루지 않는다
[ -n "$CLAUDE_HOOK_CHILD" ] && exit 0
id="${ITERM_SESSION_ID#*:}"
[ -n "$id" ] || exit 0
file="$dir/$id.json"
run="$dir/$id.run"

# 도구 호출마다 불리므로 바뀔 게 없으면 바로 끝낸다
if [ "$mode" = "tool" ]; then
  if [ -e "$file" ]; then
    # 안 본 답변이 있으면 그대로 둔다 (답변 뒤에 백그라운드 작업이 도는 경우)
    grep -q '"done"' "$file" && exit 0
  elif [ -e "$run" ]; then
    exit 0
  fi
fi

write() {  # write <파일> <종류>
  local project tmp="$dir/.tmp.$$"
  project=$(basename "$(jq -r '.cwd // empty')")
  jq -n --arg kind "$2" --arg project "$project" --argjson ts "$(date +%s)" \
    '{kind: $kind, project: $project, ts: $ts}' > "$tmp" && mv "$tmp" "$1"
}
# 감시 워커가 없으면 띄운다 (훅은 바로 끝나야 하므로 분리해서)
ensure_watch() {
  local old
  old=$(cat "$dir/.watch.pid" 2>/dev/null)
  if [ -z "$old" ] || ! kill -0 "$old" 2>/dev/null; then
    nohup python3 -c 'import os,sys; os.setsid(); os.execv(sys.argv[1], sys.argv[1:])' \
      "$0" watch >/dev/null 2>&1 &
  fi
}

mkdir -p "$dir"
case "$mode" in
  clear)
    rm -f "$file" "$run"
    ;;
  idle)
    rm -f "$run"
    ;;
  running|tool)
    rm -f "$file"
    [ -e "$run" ] || write "$run" running
    ensure_watch
    ;;
  done|question)
    rm -f "$run"
    case "$(visible_ids)" in
      *"$id"*) rm -f "$file"; exit 0 ;;
    esac
    write "$file" "$mode"
    ensure_watch
    ;;
esac
exit 0
