# /etc/profile.d/xavier-userland.sh - make login shells consistent with the userland chosen at boot by xavier-userland-select.
# On an R35 boot (the stock kernel) this file does nothing. On an R36 boot (kernel 6.18.x-gpu, R36.5.2 libs) it removes the R35-paired
# /usr/local/cuda-*/compat entries that /etc/profile.d/cuda-12.2.sh put in LD_LIBRARY_PATH and, if /etc/xavier/userland.conf asks for
# R36_CUDA_COMPAT=12.6|12.9, puts that compat directory first. Sorts after cuda-12.2.sh. POSIX sh, no globbing, no subshell for the
# list handling. (XAVIER_RUN / XAVIER_ETC are test hooks; unset in a real login shell.)
if [ -r "${XAVIER_RUN:-/run/xavier}/userland" ]; then
  read -r _xu_v <"${XAVIER_RUN:-/run/xavier}/userland" || _xu_v=
  if [ "$_xu_v" = r36 ]; then
    _xu_rest=${LD_LIBRARY_PATH:-} _xu_new=
    while [ -n "$_xu_rest" ]; do
      _xu_e=${_xu_rest%%:*}
      case $_xu_rest in *:*) _xu_rest=${_xu_rest#*:} ;; *) _xu_rest= ;; esac
      case $_xu_e in /usr/local/cuda-*/compat | '') ;; *) _xu_new=${_xu_new:+$_xu_new:}$_xu_e ;; esac
    done
    _xu_c=native
    # shellcheck disable=SC1091
    if [ -r "${XAVIER_ETC:-/etc}/xavier/userland.conf" ]; then _xu_c=$(R36_CUDA_COMPAT=native; . "${XAVIER_ETC:-/etc}/xavier/userland.conf"; echo "$R36_CUDA_COMPAT"); fi
    case $_xu_c in
      12.6 | 12.9) _xu_new=/usr/local/cuda-$_xu_c/compat${_xu_new:+:$_xu_new} ;;
    esac
    if [ -n "$_xu_new" ]; then export LD_LIBRARY_PATH=$_xu_new; else unset LD_LIBRARY_PATH; fi
    unset _xu_rest _xu_new _xu_e _xu_c
  fi
  unset _xu_v
fi
