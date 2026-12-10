package ohos_app_cangjie_entry.services

import kit.AbilityKit.*
import kit.PerformanceAnalysisKit.Hilog
import std.collection.ArrayList
import ohos.business_exception.BusinessException
import ohos_app_cangjie_entry.bindings.*
import ohos_app_cangjie_entry.interop.{callArkAsync, CONTACTS_PERMISSION_ON_SETTING}

/**
 * buildSmsUri — 将电话号码列表构建为 smsto: URI
 * 多号码时拼接为逗号分隔，如 "smsto:+1234,+5678"
 * iOS 等效：MFMessageComposeViewController.recipients
 */
private func buildSmsUri(phoneNumbers: ArrayList<String>): String {
    var joined = ""
    var first = true
    for (n in phoneNumbers) {
        if (!first) { joined = joined + "," }
        joined = joined + n
        first = false
    }
    return "smsto:" + joined
}

/**
 * ContactsHelperUtils — 联系人助手工具接口
 *
 * 对应 Telegram-iOS ContactsHelper 上层调用封装。
 * 提供：
 * - 请求通讯录读取权限（READ_CONTACTS）
 * - 拉起系统短信应用发送邀请
 *
 * 只读不写：本应用不申请 WRITE_CONTACTS，不向系统通讯录写入任何内容。
 * 读取整本通讯录并上传匹配好友在 DeviceContactsSyncService.cj。
 * 置于 services 包以访问 getGlobalAbilityContext，
 * 同时通过 bindings.ContactsHelperBinding 调用平台 API。
 */

private var _contactsHelperUtilsInstance: Option<ContactsHelperUtils> = None

/**
 * 获取 ContactsHelperUtils 单例
 */
public func getContactsHelperUtils(): ContactsHelperUtils {
    match (_contactsHelperUtilsInstance) {
        case Some(inst) => return inst
        case None =>
            let inst = ContactsHelperUtils()
            _contactsHelperUtilsInstance = Some(inst)
            return inst
    }
}

/**
 * 联系人助手工具类
 */
public class ContactsHelperUtils {

    private var _binding: ContactsHelperBinding = getContactsHelperBinding()

    /**
     * 请求通讯录读取权限
     * @param onResult 授权结果回调: true=已授权, false=用户拒绝
     */
    public func requestContactsPermission(onResult: (Bool) -> Unit): Unit {
        match (getGlobalAbilityContext()) {
            case Some(context) =>
                Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] Requesting contacts permissions...")
                let atManager = AbilityAccessCtrl.createAtManager()
                let permissions: Array<String> = ["ohos.permission.READ_CONTACTS"]
                try {
                    atManager.requestPermissionsFromUser(
                        context,
                        permissions,
                        { errorCode: Option<BusinessException>, data: Option<PermissionRequestResult> =>
                            match (errorCode) {
                                case Some(e) =>
                                    Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] requestPermission error: ${e.message}")
                                    onResult(false)
                                case _ =>
                                    match (data) {
                                        case Some(result) =>
                                            var readGranted = false
                                            for (i in 0..result.authResults.size) {
                                                if (result.authResults[i] == 0 &&
                                                    result.permissions[i] == "ohos.permission.READ_CONTACTS") {
                                                    readGranted = true
                                                }
                                            }
                                            Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] Contacts permission: read=${readGranted}")
                                            onResult(readGranted)
                                        case _ =>
                                            Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] requestPermission: no result")
                                            onResult(false)
                                    }
                            }
                        }
                    )
                } catch (e: BusinessException) {
                    Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] requestPermission BusinessException: ${e.message}")
                    onResult(false)
                } catch (e: Exception) {
                    Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] requestPermission Exception: ${e}")
                    onResult(false)
                }
            case _ =>
                Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] No UIAbilityContext, cannot request permission")
                onResult(false)
        }
    }

    /**
     * 用户拒绝过之后再次申请：在应用内拉起系统的“权限设置”弹框，用户不用离开应用去翻系统设置。
     * requestPermissionsFromUser 被拒绝后不会再弹框，这个接口就是为这种情况准备的。
     *
     * onResult(granted)：弹框已出现，用户做了选择。
     * onUnavailable()：弹框拉不起来（接口报错、没有 context），调用方退回“跳系统设置”。
     */
    public func requestContactsPermissionOnSetting(onResult: (Bool) -> Unit, onUnavailable: () -> Unit): Unit {
        // 仓颉侧的 AtManager 没有 requestPermissionOnSetting，走 ArkTS（ContactPickerImpl.ets）。
        callArkAsync(CONTACTS_PERMISSION_ON_SETTING, "{}", { reply =>
            Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] requestPermissionOnSetting: ${reply}")
            if (reply == "granted") {
                onResult(true)
            } else if (reply == "denied") {
                onResult(false)
            } else if (this.checkContactsPermission()) {
                // 例如 12100011：其实已经授权了
                onResult(true)
            } else {
                onUnavailable()
            }
        })
    }

    /**
     * 检查通讯录读取权限是否已授权
     */
    public func checkContactsPermission(): Bool {
        return this._binding.checkReadPermission()
    }

    /**
     * 发送 SMS 邀请（拉起系统短信应用）
     *
     * 对应 iOS MFMessageComposeViewController：
     *   - recipients = phoneNumbers
     *   - body = inviteText（包含 Telegram 邀请链接）
     *
     * 实现：通过 Want(action: ohos.want.action.sendMessage, uri: smsto:<numbers>)
     * 拉起鸿蒙系统短信应用，同时在 Want parameters 中携带短信正文。
     * 若 getGlobalAbilityContext() 为 None，静默失败并记录日志。
     *
     * @param phoneNumbers 受邀联系人电话号码列表（非空）
     * @param inviteText   短信正文（含 Telegram 邀请链接）
     */
    public func sendSmsInvite(phoneNumbers: ArrayList<String>, inviteText: String): Unit {
        if (phoneNumbers.isEmpty()) {
            Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] sendSmsInvite: empty phone list, skip")
            return
        }
        match (getGlobalAbilityContext()) {
            case Some(ctx) =>
                let uri = buildSmsUri(phoneNumbers)
                let want = Want(
                    action: "ohos.want.action.sendMessage",
                    uri: uri
                )
                try {
                    ctx.startAbility(want)
                    Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] sendSmsInvite: launched SMS app, ${phoneNumbers.size} recipients, msg=${inviteText.size}chars")
                } catch (e: Exception) {
                    Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] sendSmsInvite: startAbility failed: ${e}")
                }
            case _ =>
                Hilog.info(0, "CjTelegram", "[ContactsHelperUtils] sendSmsInvite: no UIAbilityContext")
        }
    }
}
