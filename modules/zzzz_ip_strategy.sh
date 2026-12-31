#!/bin/bash
# 附加模块：整理出站菜单 + IP 优先级设置
# 放入 s-singbox 的 modules/ 目录即可；删除本文件即恢复原样。
# 只影响“直连”出口；已绑定其他出站或 WARP 的节点不受影响。

ip_strategy_get() {
    local value=""
    [[ -f "${DATA_DIR}/ip_strategy" ]] && value=$(cat "${DATA_DIR}/ip_strategy")
    case "$value" in
        prefer_ipv4|prefer_ipv6|ipv4_only|ipv6_only) echo "$value" ;;
    esac
}

ip_strategy_label() {
    case "$(ip_strategy_get)" in
        prefer_ipv4) echo "IPv4 优先" ;;
        prefer_ipv6) echo "IPv6 优先" ;;
        ipv4_only)   echo "仅 IPv4" ;;
        ipv6_only)   echo "仅 IPv6" ;;
        *)           echo "默认（未设置）" ;;
    esac
}

# 把当前策略写进刚生成的 config.json，校验通过才替换
ip_strategy_patch_config() {
    local strategy tmp bin
    strategy=$(ip_strategy_get)
    [[ -n "$strategy" ]] || return 0
    tmp=$(mktemp "${SINGBOX_CONFIG}.ip.XXXXXX") || return 1
    if ! jq --arg s "$strategy" '
        .outbounds |= map(if .tag == "direct-out"
            then .domain_resolver = {server: "dns-local", strategy: $s}
            else . end)
        | if $s == "ipv4_only" then .route.rules += [{ip_version: 6, action: "reject"}]
          elif $s == "ipv6_only" then .route.rules += [{ip_version: 4, action: "reject"}]
          else . end
    ' "$SINGBOX_CONFIG" > "$tmp"; then
        rm -f "$tmp"; return 1
    fi
    bin=$(get_singbox_bin)
    if [[ -x "$bin" ]] && ! "$bin" check -c "$tmp"; then
        rm -f "$tmp"; return 1
    fi
    chmod 600 "$tmp" && mv -f "$tmp" "$SINGBOX_CONFIG"
}

# 包装原来的配置生成函数，使以后每次重新生成都保留 IP 策略
if ! declare -f _ipbase_generate_singbox_config >/dev/null; then
    eval "_ipbase_$(declare -f generate_singbox_config)"
fi
generate_singbox_config() {
    _ipbase_generate_singbox_config || return 1
    ip_strategy_patch_config && return 0
    print_error "IP 策略写入失败，正在回滚"
    rollback_data_transaction
    return 1
}

ip_strategy_has_network() {
    curl "-$1" -fsS --max-time 8 -o /dev/null https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null
}

ip_strategy_menu() {
    local choice new old family answer
    clear
    echo "===== IP 优先级设置 ====="
    echo "当前: $(ip_strategy_label)"
    echo
    echo "1. IPv4 优先"
    echo "2. IPv6 优先"
    echo "3. 仅 IPv4"
    echo "4. 仅 IPv6"
    echo "5. 恢复默认"
    echo "0. 返回"
    read -r -p "请选择 [0-5]: " choice
    case "$choice" in
        1) new=prefer_ipv4; family=4 ;;
        2) new=prefer_ipv6; family=6 ;;
        3) new=ipv4_only;   family=4 ;;
        4) new=ipv6_only;   family=6 ;;
        5) new="";          family="" ;;
        0) return 0 ;;
        *) print_error "选择无效"; return 1 ;;
    esac

    if [[ -n "$family" ]] && ! ip_strategy_has_network "$family"; then
        print_warning "检测不到本机 IPv${family} 出口"
        read -r -p "仍要设置？输入 yes 确认: " answer
        [[ "$answer" == "yes" ]] || return 0
    fi

    old=$(ip_strategy_get)
    printf '%s\n' "$new" > "${DATA_DIR}/ip_strategy"
    if apply_outbound_changes; then
        print_success "IP 策略已应用: $(ip_strategy_label)"
    else
        printf '%s\n' "$old" > "${DATA_DIR}/ip_strategy"
        return 1
    fi
}

ip_strategy_add_outbound_menu() {
    local choice
    clear
    echo "===== 添加出站 ====="
    echo " 1. HTTP          2. SOCKS"
    echo " 3. VLESS         4. VMess"
    echo " 5. Trojan        6. Shadowsocks"
    echo " 7. Hysteria2     8. TUIC"
    echo " 9. Naive        10. AnyTLS"
    echo "11. Hysteria v1  12. ShadowTLS"
    echo "13. SSH          14. Snell"
    echo "15. Tor          16. WireGuard"
    echo "17. Selector     18. URLTest"
    echo "19. Direct       20. Block"
    echo " 0. 返回"
    read -r -p "请选择协议: " choice
    case "$choice" in
        1) add_http_outbound ;; 2) add_socks_outbound ;; 3) add_vless_outbound ;; 4) add_vmess_outbound ;;
        5) add_trojan_outbound ;; 6) add_shadowsocks_outbound ;; 7) add_hysteria2_outbound ;; 8) add_tuic_outbound ;;
        9) add_naive_outbound ;; 10) add_anytls_outbound ;; 11) add_hysteria_outbound ;; 12) add_shadowtls_outbound ;;
        13) add_ssh_outbound ;; 14) add_snell_outbound ;; 15) add_tor_outbound ;; 16) add_wireguard_endpoint ;;
        17) add_selector_outbound ;; 18) add_urltest_outbound ;; 19) add_direct_outbound ;; 20) add_block_outbound ;;
        0) return 0 ;;
        *) print_error "选择无效" ;;
    esac
    wait_for_input
}

outbound_management_menu() {
    local choice
    while true; do
        clear
        echo "===== 出站规则管理 ====="
        show_outbound_status
        echo "IP 策略: $(ip_strategy_label)"
        echo
        echo "[出站]"
        echo "  1. 查看"
        echo "  2. 添加"
        echo "  3. 修改"
        echo "  4. 删除"
        echo "[节点]"
        echo "  5. 应用到节点"
        echo "  6. 恢复直连"
        echo "[网络]"
        echo "  7. IP 优先级设置"
        echo "  8. 一致性检查"
        echo
        echo "  0. 返回"
        read -r -p "请选择 [0-8]: " choice
        case "$choice" in
            1) list_outbounds; wait_for_input ;;
            2) ip_strategy_add_outbound_menu ;;
            3) modify_outbound; wait_for_input ;;
            4) delete_outbound; wait_for_input ;;
            5) apply_outbound_to_node; wait_for_input ;;
            6) disable_outbound_from_node; wait_for_input ;;
            7) ip_strategy_menu; wait_for_input ;;
            8) check_outbound_consistency verbose; wait_for_input ;;
            0) return ;;
            *) print_error "选择无效"; sleep 1 ;;
        esac
    done
}
