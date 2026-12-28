// See include/CWinFirewall.h.
#define COBJMACROS
#include <windows.h>
#include <netfw.h>
#include "CWinFirewall.h"

int ds5_firewall_state(const unsigned short *program) {
    HRESULT com = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    int initialized = SUCCEEDED(com);
    INetFwPolicy2 *policy = NULL;
    INetFwRules *rules = NULL;
    IUnknown *enumerator = NULL;
    IEnumVARIANT *each = NULL;
    int state = -1;
    if (FAILED(CoCreateInstance(&CLSID_NetFwPolicy2, NULL, CLSCTX_INPROC_SERVER, &IID_INetFwPolicy2, (void **)&policy))) goto done;
    long profiles = 0;
    if (FAILED(INetFwPolicy2_get_CurrentProfileTypes(policy, &profiles))) goto done;
    // Off on every network this computer is on now: nothing is kept out.
    int on = 0;
    for (long bit = 1; bit <= NET_FW_PROFILE2_PUBLIC; bit <<= 1) {
        VARIANT_BOOL enabled = VARIANT_FALSE;
        if ((profiles & bit) && SUCCEEDED(INetFwPolicy2_get_FirewallEnabled(policy, (NET_FW_PROFILE_TYPE2)bit, &enabled)) && enabled) on = 1;
    }
    if (!on) { state = 1; goto done; }
    if (FAILED(INetFwPolicy2_get_Rules(policy, &rules)) || FAILED(INetFwRules_get__NewEnum(rules, &enumerator))) goto done;
    if (FAILED(IUnknown_QueryInterface(enumerator, &IID_IEnumVARIANT, (void **)&each))) goto done;
    int allowed = 0, blocked = 0;
    VARIANT item;
    VariantInit(&item);
    while (IEnumVARIANT_Next(each, 1, &item, NULL) == S_OK) {
        INetFwRule *rule = NULL;
        if (item.vt == VT_DISPATCH && item.pdispVal &&
            SUCCEEDED(IDispatch_QueryInterface(item.pdispVal, &IID_INetFwRule, (void **)&rule))) {
            BSTR app = NULL;
            VARIANT_BOOL enabled = VARIANT_FALSE;
            NET_FW_RULE_DIRECTION direction = NET_FW_RULE_DIR_OUT;
            NET_FW_ACTION action = NET_FW_ACTION_ALLOW;
            long ruleProfiles = 0;
            if (SUCCEEDED(INetFwRule_get_ApplicationName(rule, &app)) && app && lstrcmpiW(app, (LPCWSTR)program) == 0 &&
                SUCCEEDED(INetFwRule_get_Enabled(rule, &enabled)) && enabled &&
                SUCCEEDED(INetFwRule_get_Direction(rule, &direction)) && direction == NET_FW_RULE_DIR_IN &&
                SUCCEEDED(INetFwRule_get_Profiles(rule, &ruleProfiles)) && (ruleProfiles & profiles) &&
                SUCCEEDED(INetFwRule_get_Action(rule, &action))) {
                if (action == NET_FW_ACTION_BLOCK) blocked = 1; else allowed = 1;
            }
            if (app) SysFreeString(app);
            INetFwRule_Release(rule);
        }
        VariantClear(&item);
    }
    // A block rule wins over an allow rule, as in the firewall itself.
    state = blocked ? 2 : allowed ? 1 : 0;
done:
    if (each) IEnumVARIANT_Release(each);
    if (enumerator) IUnknown_Release(enumerator);
    if (rules) INetFwRules_Release(rules);
    if (policy) INetFwPolicy2_Release(policy);
    if (initialized) CoUninitialize();
    return state;
}
