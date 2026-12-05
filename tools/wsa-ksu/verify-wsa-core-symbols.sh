#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

ksu_dir=${1:-"$HOME/KernelSU"}
kernel_dir=${2:-"$HOME/WSA-Linux-Kernel"}
export PATH="$HOME/clang+llvm-12.0.1-x86_64-linux-gnu-ubuntu-/bin:$PATH"
for tool in make clang nm awk sort comm tee mktemp; do
    command -v "$tool" >/dev/null || { printf 'Missing tool: %s\n' "$tool" >&2; exit 1; }
done
ksu_dir=$(cd "$ksu_dir" && pwd -P)
kernel_dir=$(cd "$kernel_dir" && pwd -P)
for file in "$ksu_dir/kernel/infra/wsa_symbols.c" "$ksu_dir/kernel/infra/wsa_symbols.h" \
    "$ksu_dir/kernel/selinux/symbols.c" "$kernel_dir/.config" "$kernel_dir/Module.symvers"; do
    [[ -f "$file" ]] || { printf 'Missing file: %s\n' "$file" >&2; exit 1; }
done
report=$(mktemp -d "${TMPDIR:-/tmp}/wsa-ksu-core.XXXXXXXX")
printf 'Reports: %s\n' "$report"
build=(make -C "$kernel_dir" M="$ksu_dir/kernel"
    ARCH=x86_64 LLVM=1 LLVM_IAS=1 CONFIG_KSU=m
    CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y)
"${build[@]}" kernelsu.o 2>&1 | tee "$report/object-build.log"

awk '{ print $2 }' "$kernel_dir/Module.symvers" | sort -u > "$report/exported.txt"
nm -u "$ksu_dir/kernel/kernelsu.o" | awk '{ print $NF }' | sort -u > "$report/required.txt"
nm --defined-only "$ksu_dir/kernel/kernelsu.o" | awk '{ print $NF }' | sort -u > "$report/defined.txt"
for symbol in ksu_wsa_symbols_init ksu_selinux_symbols_init; do
    if ! awk -v symbol="$symbol" '$0 == symbol { found = 1 } END { exit !found }' "$report/defined.txt"; then
        printf 'FAIL: %s is absent; check target configuration and Kbuild.\n' "$symbol" >&2
        exit 1
    fi
done
cat <<'SYMBOLS' | sort -u > "$report/bridge-targets.txt"
__hashtab_insert
avc_ss_reset
avtab_alloc
avtab_destroy
avtab_insert_nonunique
avtab_search_node
avtab_search_node_next
ebitmap_get_bit
ebitmap_set_bit
policydb_destroy
policydb_filenametr_search
policydb_load_isids
policydb_read
policydb_write
selinux_status_update_policyload
selnl_notify_policyload
sidtab_destroy
symtab_insert
symtab_search
audit_log_n_untrustedstring
avc_has_perm
cap_capable
cond_compute_av
current_is_single_threaded
ebitmap_cmp
ebitmap_contains
ebitmap_destroy
mls_compute_context_len
mls_context_to_sid
mls_sid_to_context
policydb_context_isvalid
security_bounded_transition
security_validate_transition
sidtab_context_to_sid
sidtab_search_entry
sidtab_sid2str_get
sidtab_sid2str_put
selinux_state
selinux_blob_sizes
__tracepoint_sys_enter
__x64_sys_close
__x64_sys_setns
__x64_sys_unshare
alloc_uid
change_pid
copy_to_kernel_nofault
ext4_unregister_sysfs
init_mm
mntns_operations
native_set_fixmap
ns_get_path
path_mount
path_umount
seccomp_filter_release
security_inode_init_security_anon
set_cred_ucounts
set_fs_pwd
strncpy_from_user_nofault
task_work_add
SYMBOLS
comm -12 "$report/required.txt" "$report/bridge-targets.txt" > "$report/direct-references.txt"
awk '/^kallsyms_/ { print }' "$report/required.txt" > "$report/kallsyms-direct-references.txt"
comm -23 "$report/required.txt" "$report/exported.txt" > "$report/object-unexported.txt"
# Kbuild supplies __this_module in its generated module object; the full build below verifies it.
awk '$0 != "__this_module" { print }' "$report/object-unexported.txt" > "$report/remaining-unexported.txt"
if [[ -s "$report/direct-references.txt" || -s "$report/kallsyms-direct-references.txt" ]]; then
    printf '\nFAIL: direct references remain:\n'
    cat "$report/direct-references.txt" "$report/kallsyms-direct-references.txt"
    exit 1
fi
if [[ -s "$report/remaining-unexported.txt" ]]; then
    printf '\nFAIL: other unexported symbols remain:\n'
    cat "$report/remaining-unexported.txt"
    exit 1
fi
printf '\nPASS: all 59 bridged symbols and kallsyms direct references are absent.\n'
printf '\nBuilding the complete module, including MODPOST:\n'
"${build[@]}" modules 2>&1 | tee "$report/module-build.log"
module="$ksu_dir/kernel/kernelsu.ko"
[[ -s "$module" ]] || { printf 'FAIL: kernelsu.ko was not produced.\n' >&2; exit 1; }
nm -u "$module" | awk '{ print $NF }' | sort -u > "$report/module-required.txt"
comm -23 "$report/module-required.txt" "$report/exported.txt" > "$report/module-unexported.txt"
if [[ -s "$report/module-unexported.txt" ]]; then
    printf '\nFAIL: the final module still needs unexported symbols:\n'
    cat "$report/module-unexported.txt"
    exit 1
fi
printf '\nPASS: complete module build and final symbol check.\nModule: %s\n' "$module"
if command -v modinfo >/dev/null; then
    printf 'vermagic: '
    modinfo -F vermagic "$module"
fi
printf 'The module has not been loaded.\nReports: %s\n' "$report"
