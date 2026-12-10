package ohos_app_cangjie_entry.core.mtproto

import kit.PerformanceAnalysisKit.Hilog
import std.collection.ArrayList

/**
 * 频道赞助消息（Telegram API Terms of Service 3.3 要求第三方客户端展示）。
 *
 * 字段取自当前层（214）的 schema，已对 core.telegram.org/schema/json?layer=214 核对：
 *
 *   sponsoredMessage#7dbf8673 flags:# recommended:flags.5?true can_report:flags.12?true
 *     random_id:bytes url:string title:string message:string
 *     entities:flags.1?Vector<MessageEntity> photo:flags.6?Photo media:flags.14?MessageMedia
 *     color:flags.13?PeerColor button_text:string sponsor_info:flags.7?string
 *     additional_info:flags.8?string min_display_duration:flags.15?int
 *     max_display_duration:flags.15?int = SponsoredMessage;
 *
 *   messages.sponsoredMessages#ffda656d flags:# posts_between:flags.0?int
 *     start_delay:flags.1?int between_delay:flags.2?int messages:Vector<SponsoredMessage>
 *     chats:Vector<Chat> users:Vector<User> = messages.SponsoredMessages;
 *   messages.sponsoredMessagesEmpty#1839490f = messages.SponsoredMessages;
 */
public class TLSponsoredMessage {
    public var randomId: Array<Byte> = Array<Byte>(0, repeat: 0)
    public var url: String = ""
    public var title: String = ""
    public var message: String = ""
    public var buttonText: String = ""
    public var sponsorInfo: String = ""
    public var additionalInfo: String = ""
    /** recommended:flags.5 —— 标签显示 "Recommended" 而不是 "Ad"。 */
    public var recommended: Bool = false
    public var canReport: Bool = false
}

let SPONSORED_MESSAGES_CTOR: UInt32 = 0xffda656d
let SPONSORED_MESSAGES_EMPTY_CTOR: UInt32 = 0x1839490f
let SPONSORED_MESSAGE_CTOR: UInt32 = 0x7dbf8673

/**
 * 解析 messages.getSponsoredMessages 的返回。
 *
 * 只取界面要用的文字字段；图片 / 媒体 / 配色整段跳过。按钮文字排在这些可选段之后，
 * 任何一段读坏都会让后面的字段错位，所以解析异常时丢弃当前这条而不是带着错位的字段展示。
 */
public func parseSponsoredMessages(data: Array<Byte>): ArrayList<TLSponsoredMessage> {
    let result = ArrayList<TLSponsoredMessage>()
    if (data.size < 4) {
        return result
    }
    try {
        let d = TLDeserializer(data)
        let ctor = d.readUInt32()
        if (ctor == SPONSORED_MESSAGES_EMPTY_CTOR) {
            return result
        }
        if (ctor != SPONSORED_MESSAGES_CTOR) {
            Hilog.info(0, "CjTelegram", "[SponsoredMessages] unexpected constructor ${ctor}")
            return result
        }
        let flags = d.readUInt32()
        if ((flags & 1u32) != 0u32) { let _ = d.readInt32() } // posts_between
        if ((flags & 2u32) != 0u32) { let _ = d.readInt32() } // start_delay
        if ((flags & 4u32) != 0u32) { let _ = d.readInt32() } // between_delay
        if (d.readUInt32() != TLConstructors.VECTOR) {
            return result
        }
        let count = d.readInt32()
        var i: Int32 = 0
        while (i < count) {
            let msgCtor = d.readUInt32()
            if (msgCtor != SPONSORED_MESSAGE_CTOR) {
                Hilog.info(0, "CjTelegram", "[SponsoredMessages] unexpected message constructor ${msgCtor}")
                return result
            }
            let mf = d.readUInt32()
            let sm = TLSponsoredMessage()
            sm.recommended = (mf & 32u32) != 0u32
            sm.canReport = (mf & 4096u32) != 0u32
            sm.randomId = d.readBytes()
            sm.url = d.readString()
            sm.title = d.readString()
            sm.message = d.readString()
            if ((mf & 2u32) != 0u32) { let _ = parseMessageEntitiesCapture(d) }
            if ((mf & 64u32) != 0u32) { skipPhoto(d) }
            if ((mf & 16384u32) != 0u32) { skipMessageMedia(d) }
            if ((mf & 8192u32) != 0u32) { skipPeerColor(d) }
            sm.buttonText = d.readString()
            if ((mf & 128u32) != 0u32) { sm.sponsorInfo = d.readString() }
            if ((mf & 256u32) != 0u32) { sm.additionalInfo = d.readString() }
            if ((mf & 32768u32) != 0u32) {
                let _ = d.readInt32() // min_display_duration
                let _ = d.readInt32() // max_display_duration
            }
            result.add(sm)
            i += 1
        }
    } catch (e: Exception) {
        Hilog.info(0, "CjTelegram", "[SponsoredMessages] parse failed after ${result.size} messages: ${e}")
    }
    return result
}
