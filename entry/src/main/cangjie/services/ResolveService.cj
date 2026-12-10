package ohos_app_cangjie_entry.services

import kit.PerformanceAnalysisKit.Hilog
import ohos_app_cangjie_entry.core.mtproto.*
import std.collection.ArrayList

/**
 * ResolveService — TelegramEngine.Resolve 解析引擎
 *
 * 对应 iOS TelegramEngine.Resolve
 * 封装 username、deep link、phone 解析的 TL 方法
 *
 * TL 方法：
 * - contacts.resolveUsername
 * - help.getDeepLinkInfo
 *
 * 复用 ContactsService.resolveUsername，扩展 getDeepLinkInfo、resolvePhoneNumber
 */
private var _resolveServiceInstance: Option<ResolveService> = None

public func getResolveService(): ResolveService {
    match (_resolveServiceInstance) {
        case Some(inst) => return inst
        case None =>
            let inst = ResolveService()
            _resolveServiceInstance = Some(inst)
            return inst
    }
}

/**
 * 解析结果：peer 类型 + ID + accessHash
 */
public class ResolvedPeer {
    public var peerType: String = ""
    public var peerId: Int64 = 0
    public var accessHash: Int64 = 0
    // 解析结果里 peer 的显示名（user: iOS displayTitle；chat/channel: title），供打开会话时作标题
    public var displayName: String = ""
    public var username: String = ""
}

/**
 * Deep link 解析结果
 */
public class DeepLinkInfo {
    public var message: String = ""
    public var updateApp: Bool = false
}

public class ResolveService {
    private let contactsService = getContactsService()
    private let realContactService = getRealContactService()

    /**
     * 解析用户名（contacts.resolveUsername）
     * 复用 ContactsService.resolveUsername
     */
    public func resolveUsername(username: String): Option<ContactDisplayData> {
        return this.contactsService.resolveUsername(username)
    }

    /**
     * 按名称解析 peer，返回 peer 类型 + ID + accessHash
     * 支持 user、chat、channel
     */
    public func resolvePeerByName(username: String): Option<ResolvedPeer> {
        Hilog.info(0, "CjTelegram", "[ResolveService] resolvePeerByName: ${username}")
        let client = getMTProtoClient()

        let req = ContactsResolveUsername()
        req.username = username

        return this.resolvedPeerFromResponse(client.sendRequest(req.toBytes()))
    }

    /**
     * 按手机号解析用户（contacts.resolvePhone），用于 t.me/+<手机号> 链接和没有用户名的个人二维码。
     * 对应 iOS _internal_resolvePeerByPhone（ResolvePeerByName.swift）：只查询，不会像
     * importContacts 那样把号码加进联系人。手机号不写日志。
     */
    public func resolvePeerByPhone(phone: String): Option<ResolvedPeer> {
        let digits = if (phone.startsWith("+")) { phone[1..phone.size] } else { phone }
        if (digits.size == 0) { return None }
        Hilog.info(0, "CjTelegram", "[ResolveService] resolvePeerByPhone")
        let req = ContactsResolvePhone()
        req.phone = digits
        return this.resolvedPeerFromResponse(getMTProtoClient().sendRequest(req.toBytes()))
    }

    /**
     * 用临时联系人 token 解析用户（contacts.importContactToken），用于 t.me/contact/<token> 二维码：
     * 对方没有用户名、又关闭了“通过手机号找到我”时，iOS 生成的就是这种限时二维码。
     * 对应 iOS _internal_importContactToken。token 是访问凭据，不写日志。
     */
    public func resolvePeerByContactToken(token: String): Option<ResolvedPeer> {
        if (token.size == 0) { return None }
        Hilog.info(0, "CjTelegram", "[ResolveService] resolvePeerByContactToken")
        let req = ContactsImportContactToken()
        req.token = token
        let responseData = getMTProtoClient().sendRequest(req.toBytes())
        if (responseData.size < 4) { return None }
        let checkD = TLDeserializer(responseData)
        let ctor = checkD.readUInt32()
        if (ctor == TLConstructors.RPC_ERROR || ctor == 0x2144ca19) {
            return None
        }
        try {
            let user = UserResponse.deserializeBoxed(TLDeserializer(responseData))
            if (user.id == 0) { return None }
            getRealChatListService().cacheUserResponse(user)
            if (user.accessHash != 0) {
                getRealMessageService().cacheUserAccessHash(user.id, user.accessHash)
            }
            let peer = ResolvedPeer()
            peer.peerType = "user"
            peer.peerId = user.id
            peer.accessHash = user.accessHash
            peer.displayName = userDisplayTitle(user.firstName, user.lastName, user.phone)
            peer.username = user.username
            return Some(peer)
        } catch (e: Exception) {
            Hilog.warn(0, "CjTelegram", "[ResolveService] resolvePeerByContactToken parse failed: ${e}")
            return None
        }
    }

    // contacts.resolvedPeer → ResolvedPeer，并把响应里带的 user / chat 写入本地缓存。
    private func resolvedPeerFromResponse(responseData: Array<UInt8>): Option<ResolvedPeer> {
        if (responseData.size == 0) {
            return None
        }

        if (responseData.size >= 4) {
            let checkD = TLDeserializer(responseData)
            let checkConstructor = checkD.readUInt32()
            if (checkConstructor == TLConstructors.RPC_ERROR || checkConstructor == 0x2144ca19) {
                return None
            }
        }

        let response = ContactsResolvedPeerResponse.deserialize(responseData)
        let peer = ResolvedPeer()
        peer.peerType = response.peer.type_
        peer.peerId = response.peer.id

        // iOS _internal_resolvePeerByName writes every peer carried by
        // contacts.resolvedPeer into Postbox before returning the resolved peer.
        // Keep the same contract here: ChatRoom and avatar loading must see the
        // identity/access hash from this response, even when the peer has never
        // appeared in the local dialog list.
        let chatListService = getRealChatListService()
        for (user in response.users) {
            chatListService.cacheUserResponse(user)
        }
        for (chat in response.chats) {
            chatListService.cacheChatResponse(chat)
        }

        if (response.peer.type_ == "user") {
            for (user in response.users) {
                if (user.id == response.peer.id) {
                    peer.accessHash = user.accessHash
                    peer.displayName = userDisplayTitle(user.firstName, user.lastName, user.phone)
                    peer.username = user.username
                    let msgService = getRealMessageService()
                    if (user.accessHash != 0) {
                        msgService.cacheUserAccessHash(user.id, user.accessHash)
                    }
                    return Some(peer)
                }
            }
        } else if (response.peer.type_ == "chat" || response.peer.type_ == "channel") {
            // iOS resolvePeerByName：contacts.resolvedPeer 的 chats/users 先 updatePeers 写入 Postbox，
            // 打开会话时 getHistory 的 InputPeer（access_hash）与 Join 面板的 participationStatus
            // （channel.left）都从这份 peer 取。此前频道分支只取标题、不入缓存，经链接进入未加入的
            // 公开频道时 getHistory 拿不到 access_hash（历史为空），Join 面板也无从判断。
            let chatListSvc = getRealChatListService()
            for (chat in response.chats) {
                chatListSvc.cacheChatResponse(chat)
            }
            for (user in response.users) {
                chatListSvc.cacheUserResponse(user)
            }
            for (chat in response.chats) {
                if (chat.id == response.peer.id) {
                    peer.accessHash = chat.accessHash
                    peer.displayName = chat.title
                    peer.username = chat.username
                    return Some(peer)
                }
            }
        }

        return Some(peer)
    }

    /**
     * 解析 t.me/ 等 deep link 路径（help.getDeepLinkInfo）
     */
    public func resolveDeepLink(path: String): Option<DeepLinkInfo> {
        Hilog.info(0, "CjTelegram", "[ResolveService] resolveDeepLink: ${path}")
        let client = getMTProtoClient()

        let req = HelpGetDeepLinkInfo()
        req.path = path

        let responseData = client.sendRequest(req.toBytes())

        if (responseData.size == 0) {
            return None
        }

        if (responseData.size >= 4) {
            let checkD = TLDeserializer(responseData)
            let checkConstructor = checkD.readUInt32()
            if (checkConstructor == TLConstructors.RPC_ERROR || checkConstructor == 0x2144ca19) {
                return None
            }
        }

        match (DeepLinkInfoResponse.deserialize(responseData)) {
            case Some(info) =>
                let result = DeepLinkInfo()
                result.message = info.message
                result.updateApp = info.updateApp
                return Some(result)
            case None => return None
        }
    }

    /**
     * 通过手机号解析用户（contacts.importContacts）
     * 复用 RealContactService.importContact
     */
    public func resolvePhoneNumber(phone: String): Option<ContactDisplayData> {
        return this.realContactService.importContact(phone, "", "")
    }
}
