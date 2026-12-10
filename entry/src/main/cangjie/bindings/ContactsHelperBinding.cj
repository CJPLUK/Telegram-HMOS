package ohos_app_cangjie_entry.bindings

import kit.AbilityKit.*
import kit.PerformanceAnalysisKit.Hilog

/**
 * ContactsHelperBinding — 系统通讯录平台封装层
 *
 * 只保留两件事：通讯录读取权限检查，以及联系人数据模型。
 *
 * 读取整本通讯录不在这里做：Cangjie SDK 没有 ContactsKit 绑定，走 ArkTS 的
 * @ohos.contact queryContacts（ets/interop/impls/ContactPickerImpl.ets 的
 * QUERY_DEVICE_CONTACTS），由 services/DeviceContactsSyncService.cj 消费。
 * 本应用不申请 WRITE_CONTACTS，不写系统通讯录。
 */

/**
 * 系统联系人数据（与 CNContact 等效的简化模型）
 * iOS 对应：CNContact (firstName, lastName, phoneNumbers)
 */
public class SystemContactData {
    public var displayName: String = ""
    public var firstName: String = ""
    public var lastName: String = ""
    public var phoneNumber: String = ""

    public init() {}

    public init(displayName: String, firstName: String, lastName: String, phoneNumber: String) {
        this.displayName = displayName
        this.firstName = firstName
        this.lastName = lastName
        this.phoneNumber = phoneNumber
    }
}

private var _contactsHelperBindingInstance: Option<ContactsHelperBinding> = None

/**
 * 获取 ContactsHelperBinding 单例
 */
public func getContactsHelperBinding(): ContactsHelperBinding {
    match (_contactsHelperBindingInstance) {
        case Some(inst) => return inst
        case None =>
            let inst = ContactsHelperBinding()
            _contactsHelperBindingInstance = Some(inst)
            return inst
    }
}

public class ContactsHelperBinding {

    /**
     * 检查通讯录读取权限是否已授权
     * @return true 表示 READ_CONTACTS 已授权
     */
    public func checkReadPermission(): Bool {
        try {
            let atManager = AbilityAccessCtrl.createAtManager()
            let bundleInfo = BundleManager.getBundleInfoForSelf(BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION)
            let tokenID = bundleInfo.appInfo.accessTokenId
            let granted = atManager.checkAccessToken(tokenID, "ohos.permission.READ_CONTACTS")
            return granted == GrantStatus.PermissionGranted
        } catch (e: Exception) {
            Hilog.info(0, "CjTelegram", "[ContactsHelperBinding] checkReadPermission error")
            return false
        }
    }
}
