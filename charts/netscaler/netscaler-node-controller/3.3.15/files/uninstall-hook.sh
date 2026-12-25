#!/bin/sh
# Helm pre-delete hook: delete the CNC ConfigMap so the node controller removes its NetScaler
# configuration, wait until it deletes <router>-vtep, and end with one RESULT line. Always exits 0.

num() { case "$1" in '' | *[!0-9]*) echo "$2" ;; *) echo "$1" ;; esac; }
WAIT=$(num "${WAIT_SECONDS:-}" 180)
GRACE=$(num "${GRACE_SECONDS:-}" 30)
POLL=$(num "${POLL_SECONDS:-}" 3)
[ "$POLL" -ge 1 ] || POLL=1
CTL_EVERY=$(num "${CONTROLLER_CHECK_SECONDS:-}" 15)
NS=${NAMESPACE:-}
CNC=${CNC_CONFIGMAP:-}
ROUTER=${ROUTER_NAME:-}
VTEP="$ROUTER-vtep"
CTL_SEL=${CONTROLLER_SELECTOR:-}
DEPLOY=${CONTROLLER_DEPLOYMENT:-"<node controller Deployment>"}
ROUTER_SEL="app.kubernetes.io/name=kube-cnc-router,app.kubernetes.io/managed-by=citrix-node-controller"
# Annotation values are free text: kubectl quotes them (ASCII, control characters escaped), one per line.
VTEP_TPL='{{.metadata.name}}{{"\n"}}{{with .metadata.annotations}}{{with index . "cnc.citrix.com/cnc-configmap"}}{{printf "%+q" .}}{{end}}{{"\n"}}{{with index . "cnc.citrix.com/teardown-error"}}{{printf "%+q" .}}{{end}}{{end}}'
# One line per router pod without an owner: "-" when it is being deleted, its name and its quoted node-id annotation.
PODS_TPL='{{range .items}}{{if not .metadata.ownerReferences}}{{if .metadata.deletionTimestamp}}-{{end}}{{.metadata.name}} {{with .metadata.annotations}}{{with index . "cnc.citrix.com/node-id"}}{{printf "%+q" .}}{{end}}{{end}}{{"\n"}}{{end}}{{end}}'
NL='
'
ERRF="${TMPDIR:-/tmp}/uninstall-hook.err"
MARK="${TMPDIR:-/tmp}/uninstall-hook.result"
DOC='"Uninstalling the Chart" in the netscaler-node-controller chart README'
ENDPOINT_IP=""
ERR=""

now() { num "$(date +%s)" 0; }
log() { printf '%s [%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" "$2"; }
START=$(now)
DEADLINE=$((START + WAIT))

# No client-config flag such as --request-timeout: any one makes kubectl skip the in-cluster config. Each call
# ends within KC s and none runs past DEADLINE + 3*KC, well before the Job deadline (WAIT + 90 s).
KC=$(num "${KUBECTL_SECONDS:-}" 10)
[ "$KC" -ge 1 ] || KC=1
kc() {
    lim=$((DEADLINE + 3 * KC - $(now)))
    [ "$lim" -le "$KC" ] || lim=$KC
    if [ "$lim" -lt 1 ]; then
        # No call is made: say which limit is over, and keep the error of the last call that ran.
        prev=$(lasterr)
        case "$prev" in
        "no time left"*) ;;
        *) printf '%s\n' "no time left for kubectl (the ${WAIT}s wait and the $((3 * KC))s after it are over)${prev:+; the last call: $prev}" >"$ERRF" ;;
        esac
        return 1
    fi
    timeout "$lim" kubectl -n "$NS" "$@" 2>"$ERRF" && return 0
    krc=$?
    # A stopped call leaves no reason (GNU timeout exits 124, busybox timeout 143 with only "Terminated"): log this
    # one. Neither sends KILL here, so 137 (such as out of memory) is not reported as a timeout.
    case "$krc" in 124 | 143) echo "kubectl did not answer within ${lim}s" >"$ERRF" ;; esac
    return "$krc"
}
# plain <text>: one line without control characters, at most 300 bytes.
plain() { printf '%s' "$1" | tr '\n' ' ' | tr -d '\000-\037\177' | cut -c1-300; }
# lasterr: the kubectl error without its klog lines ("E1119 10:00:00.000000 37 x.go:1] ..."), whose time and PID
# change on every call; all of it when nothing else is left.
lasterr() {
    txt=$(grep -v -E '^[IWEF][0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]+ +[0-9]+ [^ ]+:[0-9]+\] ' "$ERRF" 2>/dev/null)
    [ -n "$txt" ] || txt=$(cat "$ERRF" 2>/dev/null)
    plain "$txt"
}
# shown <value>: an annotation value as kubectl quoted it, cut to 300 characters.
shown() { if [ "${#1}" -le 300 ]; then printf '%s' "$1"; else printf '%.300s...' "$1"; fi; }
# bare <value>: the value without the time of the attempt that the node controller appends.
bare() { printf '%s' "${1% (at *}"; }
# remaining: seconds until END, never below 0 (the steps before the wait can take longer than WAIT).
remaining() { secs=$((END - $(now))); [ "$secs" -gt 0 ] || secs=0; echo "$secs"; }

# valid_name <name>: a DNS-1123 subdomain, as the node controller requires of a binding.
valid_name() {
    case "$1" in
    '' | *[!abcdefghijklmnopqrstuvwxyz0123456789.-]* | [.-]* | *[.-] | *..* | *.-* | *-.*) return 1 ;;
    esac
    [ "${#1}" -le 253 ]
}

# Sets VT (absent, present or error), BOUND_Q and REASON (as kubectl quoted them) and BOUND from <router>-vtep.
read_vtep() {
    BOUND_Q=""
    BOUND=""
    REASON=""
    if ! out=$(kc get configmap "$VTEP" --ignore-not-found -o "go-template=$VTEP_TPL"); then
        VT=error
        ERR=$(lasterr)
        return 1
    fi
    case "$out" in
    "") VT=absent ;;
    "$VTEP" | "$VTEP$NL"*)
        VT=present
        rest=${out#"$VTEP"}
        rest=${rest#"$NL"}
        BOUND_Q=${rest%%"$NL"*}
        case "$rest" in *"$NL"*) REASON=${rest#*"$NL"} ;; esac
        BOUND=${BOUND_Q#\"}
        BOUND=${BOUND%\"}
        ;;
    *)
        VT=error
        ERR="unexpected reply: $(plain "$out")"
        return 1
        ;;
    esac
    return 0
}

# What the binding of <router>-vtep means, as the node controller decides it: ours; other (another existing ConfigMap:
# it skips the removal); stale (no valid name, a router ConfigMap of ours, or no such ConfigMap); unknown (cannot be read).
owner() {
    if [ "$BOUND" = "$CNC" ]; then
        echo ours
    elif [ "$BOUND" = "$ROUTER" ] || [ "$BOUND" = "$VTEP" ] || ! valid_name "$BOUND"; then
        echo stale
    elif cm=$(kc get configmap "$BOUND" --ignore-not-found -o name); then
        if [ -n "$cm" ]; then echo other; else echo stale; fi
    else
        echo unknown
    fi
}

# bind_note <owner>: say once what a stale or unreadable binding means for the removal.
bind_note() {
    case "$1" in
    stale)
        if [ "$BOUND" = "$ROUTER" ] || [ "$BOUND" = "$VTEP" ]; then
            why="which is a router ConfigMap of this release"
        elif valid_name "$BOUND"; then
            why="which does not exist"
        else
            why="which is not a valid name"
        fi
        note="ConfigMap $VTEP names node controller ConfigMap $(shown "$BOUND_Q"), $why: that binding is stale, so the node controller removes the router state"
        level=INFO
        ;;
    unknown)
        note="Cannot read ConfigMap $BOUND, which ConfigMap $VTEP names ($(lasterr)); the node controller keeps the removal pending until it can read it"
        level=WARN
        ;;
    *) return 0 ;;
    esac
    [ "$note" != "$LAST_NOTE" ] || return 0
    LAST_NOTE=$note
    log "$level" "$note"
}

# router_pods [live]: number of router pods of this release (live: not being deleted), or "?" on an API error. Like
# the node controller, count only pods without an owner named <router>-<node-id annotation>, never by name prefix.
router_pods() {
    only_live=${1:-}
    pods=$(kc get pods -l "$ROUTER_SEL" -o "go-template=$PODS_TPL") || { echo "?"; return 0; }
    printf '%s\n' "$pods" | {
        n=0
        while IFS= read -r p; do
            case "$p" in -*) [ -z "$only_live" ] || continue; p=${p#-} ;; esac
            id=${p#* \"}
            id=${id%\"}
            [ "$p" != "$ROUTER-$id \"$id\"" ] || n=$((n + 1))
        done
        echo "$n"
    }
}

# "none" when neither the router ConfigMap nor live router pods exist (the node controller deletes <router>-vtep
# right after it deletes the router pods), "left" when one does, "?" on an API error.
router_state() {
    cm=$(kc get configmap "$ROUTER" --ignore-not-found -o name) || { echo "?"; return 0; }
    [ -z "$cm" ] || { echo left; return 0; }
    case "$(router_pods live)" in
    0) echo none ;;
    "?") echo "?" ;;
    *) echo left ;;
    esac
}

# One line per node controller pod: "<name> <phase> <container>:<ready>/<restarts>/<waiting>...|<deletionTimestamp>".
ctl_pods() {
    kc get pods -l "$CTL_SEL" -o 'jsonpath={range .items[*]}{.metadata.name} {.status.phase}{range .status.containerStatuses[*]} {.name}:{.ready}/{.restartCount}/{.state.waiting.reason}{end}|{.metadata.deletionTimestamp}{"\n"}{end}'
}

# Number of node controller pods that are not being deleted and not finished (Failed, such as Evicted, or
# Succeeded), or "?" on an API error.
live_controllers() {
    pods=$(ctl_pods) || { echo "?"; return 0; }
    printf '%s\n' "$pods" | grep -v -E '^[^ ]+ (Failed|Succeeded)[ |]' | grep -c '|$'
}

ctl_summary() {
    pods=$(ctl_pods) || { printf 'unknown (%s)\n' "$(lasterr)"; return 0; }
    s=$(printf '%s\n' "$pods" | sed -e '/^$/d' -e 's/|$//' -e 's/|.*/ (being deleted)/' | tr '\n' ';' | tr -d '\000-\037\177')
    printf '%s\n' "${s:-none}"
}

hint() {
    case "$1" in
    '"credential-rejected'*) echo "NetScaler rejected the login of the node controller (adcCredentialSecret or the Vault files). While this release is installed, fix the credential and the node controller retries: it re-reads the Vault files, but reads adcCredentialSecret only at start, so after fixing the Secret run 'kubectl -n $NS rollout restart deployment/$DEPLOY' before you run helm uninstall again. After a fix on NetScaler that keeps the Vault value, run that restart too, once NetScaler accepts the value. Once helm has deleted the release, clean up by hand." ;;
    '"adc-certificate'*) echo "The NetScaler certificate failed validation (for example its CA, its validity dates, or a SAN for nsIP), or NetScaler answered with a redirect, which the node controller did not follow; the node controller log names the cause." ;;
    '"adc-unreachable'*) echo "The node controller cannot reach NetScaler ${NS_IP:-}." ;;
    '"adc-error'*) echo "NetScaler returned an error, or configuration was left after the removal." ;;
    '"k8s-error'*) echo "Kubernetes did not delete the router pods or ConfigMaps." ;;
    *) echo "The reason is not a known one." ;;
    esac
}

manual() {
    ip=${ENDPOINT_IP:-"<overlay SNIP: EndpointIP of ConfigMap $ROUTER>"}
    log INFO "Manual cleanup, as described in $DOC:"
    if [ -n "${CLUSTER_NAME:-}" ]; then
        log INFO "  NetScaler ${NS_IP:-}: rm ns pbr cnc-${CLUSTER_NAME}_<first IP>-<last IP> (each node: the first and last IP of its pod CIDR, as show ns pbr lists them); apply ns pbrs; rm vxlan ${VNID:-}; unset netprofile cnc-${CLUSTER_NAME}_netprof -srcIP; rm ns ip $ip"
    else
        log INFO "  NetScaler ${NS_IP:-}: rm route <pod network> <netmask> <gateway in ${NETWORK:-}> (each node); rm vxlan ${VNID:-}; rm ns ip $ip"
    fi
    log INFO "  Do not remove the vtepIP SNIP. Kubernetes: delete the router pods of this release (no owner, named $ROUTER-<their cnc.citrix.com/node-id>), then the router ConfigMaps:"
    log INFO "  kubectl -n $NS get pods -l app.kubernetes.io/name=kube-cnc-router -o go-template='{{range .items}}{{if and (not .metadata.ownerReferences) .metadata.annotations}}{{if eq .metadata.name (printf \"$ROUTER-%v\" (index .metadata.annotations \"cnc.citrix.com/node-id\"))}}pod/{{.metadata.name}}{{\"\\n\"}}{{end}}{{end}}{{end}}' | xargs -r kubectl -n $NS delete"
    log INFO "  kubectl -n $NS delete configmap $ROUTER $VTEP --ignore-not-found"
}

# result <level> <token>: the last line of every run. TERM no longer stops the script here, so the line is written.
result() {
    trap '' TERM
    { : >"$MARK"; } 2>/dev/null
    log "$1" "RESULT=$2 elapsed=$(($(now) - START))s"
    exit 0
}

# finish <level> <token> <message>: report an outcome other than done, with the cleanup to do, and stop.
finish() {
    log "$1" "$3"
    if [ "$2" = skipped ]; then
        log INFO "Delete ConfigMap $VTEP only if no node controller uses it; see $DOC"
    else
        manual
    fi
    result "$1" "$2"
}

# finished <message> [notes]: the removal is complete.
finished() {
    log INFO "$1"
    if [ -n "${2:-}" ]; then
        n=$(router_pods)
        case "$n" in
        0 | "?") ;;
        *) log INFO "$n router pods are still stopping; each removes the VXLAN interface and rules of its node as it exits" ;;
        esac
        [ -z "${CLUSTER_NAME:-}" ] || log INFO "Netprofile cnc-${CLUSTER_NAME}_netprof is kept with its source IP unset; remove it with 'rm netprofile cnc-${CLUSTER_NAME}_netprof' when nothing else uses it"
    fi
    result INFO "done"
}

# No completion signal: give the node controller a short time, then report unknown.
start_grace() {
    MODE=grace
    WHY=$1
    END=$(($(now) + GRACE))
    [ "$END" -le "$DEADLINE" ] || END=$DEADLINE
    log WARN "$WHY; giving the node controller ${GRACE}s, but the result cannot be confirmed"
}

# <router>-vtep is gone: done after a signal; without one, done only when there was no router state at all.
on_absent() {
    [ -z "$SEEN" ] || finished "The node controller removed its NetScaler configuration, router pods and router ConfigMap in $(($(now) - START))s" notes
    st=$(router_state)
    if [ "$st" = none ]; then
        [ -n "$STATE_LEFT" ] || finished "No router state is left: no ConfigMap $VTEP or $ROUTER, and no router pods except ones being deleted" notes
        finish WARN unknown "The router ConfigMap and router pods are gone or being deleted, but without ConfigMap $VTEP the NetScaler removal cannot be confirmed. Check NetScaler ${NS_IP:-}."
    fi
    STATE_LEFT=1
    [ "$MODE" != grace ] || return 0
    if [ "$st" = "?" ]; then
        why="ConfigMap $VTEP does not exist and the router state cannot be read ($(lasterr))"
    else
        why="ConfigMap $VTEP does not exist but router state is left"
    fi
    if [ "${1:-}" = final ]; then
        MODE=grace
        WHY=$why
    else
        start_grace "$why"
    fi
}

main() {
    # The names reach kubectl as arguments: one that starts with "-" would be read as an option, such as --all.
    if [ -z "$NS" ] || ! valid_name "$CNC" || ! valid_name "$VTEP"; then
        log ERROR "NAMESPACE must be set, and CNC_CONFIGMAP and ROUTER_NAME must be valid ConfigMap names; nothing was removed."
        result ERROR not-run
    fi
    log INFO "Removing the NetScaler configuration of node controller ConfigMap $CNC (router $ROUTER, namespace $NS); waiting up to ${WAIT}s"
    if ! command -v kubectl >/dev/null 2>&1; then
        finish WARN not-run "This image has no kubectl (Node Controller older than 3.3), so the NetScaler configuration was not removed."
    fi
    if ! command -v timeout >/dev/null 2>&1; then
        finish ERROR not-run "This image has no timeout command, which bounds every kubectl call, so the NetScaler configuration was not removed."
    fi

    # A 3.3 controller binds <router>-vtep to its ConfigMap and deletes it last, when NetScaler is clean.
    tries=1
    until read_vtep; do
        [ "$tries" -lt 3 ] || break
        tries=$((tries + 1))
        sleep 2
    done
    FIRST=$VT
    STALE=$REASON
    [ "$FIRST" != error ] || log WARN "Cannot read ConfigMap $VTEP: $ERR"
    [ -z "$STALE" ] || log INFO "ConfigMap $VTEP carries an earlier error ($(shown "$STALE")); only a new error counts"
    ENDPOINT_IP=$(kc get configmap "$ROUTER" --ignore-not-found -o 'jsonpath={.data.EndpointIP}') || ENDPOINT_IP=""
    case "$ENDPOINT_IP" in *[!0123456789abcdefABCDEF.:]*) ENDPOINT_IP="" ;; esac

    # Deleting the CNC ConfigMap starts the removal in the node controller.
    tries=1
    until out=$(kc delete configmap "$CNC" --ignore-not-found --wait=false); do
        [ "$tries" -lt 3 ] || finish ERROR not-run "Cannot delete ConfigMap $CNC: $(lasterr). Helm deletes the node controller next, so the NetScaler configuration stays."
        tries=$((tries + 1))
        sleep 2
    done
    if [ -n "$out" ]; then
        log INFO "Deleted ConfigMap $CNC; the node controller now removes its NetScaler configuration"
    else
        log INFO "ConfigMap $CNC was already deleted"
    fi

    MODE=signal
    END=$DEADLINE
    SEEN=""
    STATE_LEFT=""
    WHY=""
    LAST_NOTE=""
    case "$FIRST" in
    present)
        if [ -z "$BOUND_Q" ]; then
            start_grace "ConfigMap $VTEP is not bound to $CNC (node controller older than 3.3, or not started)"
        else
            o=$(owner)
            [ "$o" != other ] || finish WARN skipped "ConfigMap $VTEP belongs to node controller ConfigMap $(shown "$BOUND_Q"), which exists, not $CNC: that controller keeps the router state, so nothing was removed."
            bind_note "$o"
            SEEN=1
        fi
        ;;
    absent) on_absent ;;
    esac
    [ "$MODE" = grace ] || log INFO "Waiting up to $(remaining)s; the node controller deletes ConfigMap $VTEP last, when NetScaler is clean"

    last_api=""
    last_reason=""
    cur_reason=""
    noctl=0
    next_ctl=$(($(now) + CTL_EVERY))
    while :; do
        t=$(now)
        [ "$t" -lt "$END" ] || break
        left=$((END - t))
        [ "$left" -le "$POLL" ] || left=$POLL
        sleep "$left"
        if read_vtep; then
            last_api=""
            # An error from before the delete counts again only after it changed or went away.
            [ -z "$STALE" ] || [ "$REASON" = "$STALE" ] || STALE=""
            if [ "$VT" = absent ]; then
                on_absent
            else
                cur_reason=$REASON
                o=""
                if [ -n "$BOUND_Q" ]; then
                    o=$(owner)
                    [ "$o" != other ] || finish WARN skipped "ConfigMap $VTEP now belongs to node controller ConfigMap $(shown "$BOUND_Q"), which exists, not $CNC: that controller keeps the router state."
                    bind_note "$o"
                fi
                new=""
                [ -z "$REASON" ] || [ "$REASON" = "$STALE" ] || new=$REASON
                if [ -n "$o" ] || [ -n "$new" ]; then
                    if [ "$MODE" = grace ]; then
                        MODE=signal
                        END=$DEADLINE
                        log INFO "The node controller now reports through ConfigMap $VTEP; waiting up to $(remaining)s"
                    fi
                    SEEN=1
                fi
                # Every failed attempt carries a new time: one retried reason is reported once.
                if [ -n "$new" ] && [ "$(bare "$new")" != "$last_reason" ]; then
                    last_reason=$(bare "$new")
                    case "$new" in
                    '"credential-rejected'* | '"adc-certificate'*)
                        finish ERROR error "The node controller could not remove its NetScaler configuration: $(shown "$new"). $(hint "$new") This does not clear without a fix."
                        ;;
                    esac
                    log WARN "The node controller reports: $(shown "$new"). $(hint "$new") It retries; waiting up to $(remaining)s more"
                fi
            fi
        else
            [ "$ERR" = "$last_api" ] || log WARN "Cannot read ConfigMap $VTEP (retrying): $ERR"
            last_api=$ERR
        fi
        # The removal needs a running node controller: stop early when there is none.
        if [ "$MODE" = signal ] && [ -n "$CTL_SEL" ] && [ "$(now)" -ge "$next_ctl" ]; then
            next_ctl=$(($(now) + CTL_EVERY))
            case "$(live_controllers)" in
            0) noctl=$((noctl + 1)) ;;
            *) noctl=0 ;;
            esac
            [ "$noctl" -lt 2 ] || finish ERROR error "No node controller pod is running (scaled to 0, or only finished pods such as Evicted ones), so nothing removes the NetScaler configuration. Node controller pods: $(ctl_summary)"
        fi
    done

    # One last read, so that a removal that ends at the deadline still counts.
    if read_vtep && [ "$VT" = absent ]; then
        on_absent final
    fi
    if [ "$MODE" = grace ]; then
        finish WARN unknown "No completion signal after ${GRACE}s: $WHY. Check NetScaler ${NS_IP:-}."
    fi
    finish WARN timeout "ConfigMap $VTEP still exists after ${WAIT}s: the node controller did not finish.${cur_reason:+ Its last error: $(shown "$cur_reason").}${last_api:+ Last API error: $last_api.} Node controller pods: $(ctl_summary)"
}

rm -f "$MARK"
(
    set -u
    main
) &
pid=$!
# The pod gets TERM at the Job deadline or when the Job is deleted; still report once and exit 0.
stopped=""
trap 'stopped=1' TERM INT
wait "$pid"
rc=$?
if [ -n "$stopped" ]; then
    # result() ignores TERM: wait for a RESULT line that it is writing, and let no second TERM end that wait (the
    # shell's "Terminated" stays out of the log).
    trap '' TERM INT
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    if [ ! -f "$MARK" ]; then
        log WARN "Stopped by Kubernetes before the cleanup finished (Job deadline, or the Job was deleted); see $DOC"
        log WARN "RESULT=timeout elapsed=$(($(now) - START))s"
    fi
    exit 0
fi
if [ ! -f "$MARK" ]; then
    log ERROR "The cleanup script stopped unexpectedly (exit $rc); see the lines above and $DOC"
    log ERROR "RESULT=error elapsed=$(($(now) - START))s"
fi
exit 0
