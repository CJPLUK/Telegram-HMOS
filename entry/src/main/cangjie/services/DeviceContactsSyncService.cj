package ohos_app_cangjie_entry.services

import kit.PerformanceAnalysisKit.Hilog
import kit.CoreFileKit.*
import std.collection.ArrayList
import std.collection.HashMap
import std.collection.HashSet
import std.convert.*
import std.sync.*
import std.time.DateTime
import ohos_app_cangjie_entry.core.mtproto.*
import ohos_app_cangjie_entry.interop.{callArkOnJSTask, QUERY_DEVICE_CONTACTS}

/**
 * DeviceContactsSyncService — uploads the phone's address book to Telegram so
 * that contacts who already use Telegram show up in the contact list.
 *
 * Counterpart of Telegram-iOS
 *   submodules/TelegramCore/Sources/State/ContactSyncManager.swift  (pushDeviceContacts)
 *   submodules/TelegramUI/Sources/DeviceContactDataManager.swift    (importable contacts)
 *   submodules/TelegramUI/Sources/ApplicationContext.swift:787-797  (gated by ContactsSettings.synchronizeContacts)
 *
 * What is kept from the iOS flow:
 *   - nothing is read or sent unless READ_CONTACTS is granted AND "Sync Contacts" is on;
 *   - one entry per phone number, the first contact that carries the number wins;
 *   - only numbers that are new, renamed, or due for a retry are sent, in batches of 500
 *     (contacts.importContacts); what was sent is remembered per account so the next
 *     run sends nothing when the address book has not changed;
 *   - numbers the server answers with retry_contacts wait 24 hours.
 * What is left out: iOS also re-runs on every address-book change notification; here a
 * sync runs at the three trigger points (main screen shown, permission granted, setting
 * switched on), so an edit is picked up at the next one.
 *
 * Phone numbers and names are never written to the log, only counts.
 */

private let SYNC_BATCH_SIZE: Int64 = 500
private let SYNC_RETRY_INTERVAL_SECONDS: Int64 = 24 * 60 * 60
// A run that has not finished after this long is assumed lost (the ArkTS reply never
// came back) and no longer blocks the next one.
private let SYNC_STUCK_AFTER_SECONDS: Int64 = 5 * 60
// Shorter numbers are service codes, not people; they are not uploaded.
private let SYNC_MIN_PHONE_DIGITS: Int64 = 5
// Field separator of the QUERY_DEVICE_CONTACTS reply (ets/interop/impls/ContactPickerImpl.ets).
private let SYNC_FIELD_SEPARATOR: String = "\u{1F}"
// contacts.importedContacts#77d01c3b
private let IMPORTED_CONTACTS_CONSTRUCTOR: UInt32 = 0x77d01c3b

private class DeviceContactEntry {
    let phone: String
    let firstName: String
    let lastName: String

    init(phone: String, firstName: String, lastName: String) {
        this.phone = phone
        this.firstName = firstName
        this.lastName = lastName
    }
}

/** What was last sent for one phone number (iOS TelegramDeviceContactImportedData). */
private class ImportedContactRecord {
    var firstName: String
    var lastName: String
    // true = the server asked to retry this number later; timestamp is when it was tried.
    var retryLater: Bool
    var timestamp: Int64

    init(firstName: String, lastName: String, retryLater: Bool, timestamp: Int64) {
        this.firstName = firstName
        this.lastName = lastName
        this.retryLater = retryLater
        this.timestamp = timestamp
    }
}

private func syncNowSeconds(): Int64 {
    return DateTime.now().toUnixTimeStamp().toSeconds()
}

/**
 * Digits of a phone number as typed in the address book, with a leading "+" kept.
 * The server resolves national-format numbers against the account's own country, the
 * same as it does for iOS. Returns "" for numbers too short to be a person.
 */
private func normalizeDevicePhone(raw: String): String {
    let sb = StringBuilder()
    var digits: Int64 = 0
    var started = false
    for (r in raw.toRuneArray()) {
        if (r >= r'0' && r <= r'9') {
            sb.append(r)
            digits = digits + 1
            started = true
        } else if (r == r'+' && !started) {
            sb.append(r)
            started = true
        }
    }
    if (digits < SYNC_MIN_PHONE_DIGITS) {
        return ""
    }
    return sb.toString()
}

private func phoneDigits(phone: String): String {
    let sb = StringBuilder()
    for (r in phone.toRuneArray()) {
        if (r >= r'0' && r <= r'9') {
            sb.append(r)
        }
    }
    return sb.toString()
}

/** Names go into a tab-separated file; keep tabs and line breaks out of them. */
private func storeSafeName(name: String): String {
    let sb = StringBuilder()
    for (r in name.toRuneArray()) {
        if (r == r'\t' || r == r'\n' || r == r'\r') {
            sb.append(r' ')
        } else {
            sb.append(r)
        }
    }
    return sb.toString().trimAscii()
}

private var _deviceContactsSyncServiceInstance: Option<DeviceContactsSyncService> = None

public func getDeviceContactsSyncService(): DeviceContactsSyncService {
    match (_deviceContactsSyncServiceInstance) {
        case Some(inst) => return inst
        case None =>
            let inst = DeviceContactsSyncService()
            _deviceContactsSyncServiceInstance = Some(inst)
            return inst
    }
}

public class DeviceContactsSyncService {
    private let _running = AtomicBool(false)
    private let _startedAt = AtomicInt64(0)

    /**
     * Start a sync if one is allowed and none is running. Returns immediately; the
     * address book is read on the ArkTS side and the upload runs on a background thread.
     * Safe to call from any thread and as often as convenient: when the address book
     * has not changed since the last run, nothing is sent.
     */
    public func requestSync(reason: String): Unit {
        if (!isDeviceContactsSyncEnabled()) {
            return
        }
        if (!getContactsHelperUtils().checkContactsPermission()) {
            return
        }
        let userId = getCurrentUserId()
        if (userId == 0) {
            return
        }
        let now = syncNowSeconds()
        if (!this._running.compareAndSwap(false, true)) {
            if (now - this._startedAt.load() < SYNC_STUCK_AFTER_SECONDS) {
                return
            }
            Hilog.info(0, "CjTelegram", "[DeviceContactsSync] previous run never finished, starting over")
        }
        this._startedAt.store(now)
        Hilog.info(0, "CjTelegram", "[DeviceContactsSync] start, reason=${reason}")
        callArkOnJSTask(QUERY_DEVICE_CONTACTS, "{}", { reply: String =>
            let _ = spawn {
                try {
                    this.runSync(userId, reply)
                } catch (e: Exception) {
                    Hilog.info(0, "CjTelegram", "[DeviceContactsSync] failed: ${e}")
                }
                this._running.store(false)
            }
        })
    }

    /**
     * Forget what was uploaded for the signed-in account. Called by "Delete Synced
     * Contacts" (iOS clearDeviceContactImportInfoIdentifiers), so that switching sync
     * back on uploads the address book again instead of treating it as already sent.
     */
    public func clearImportedState(): Unit {
        this.clearImportedState(getCurrentUserId())
    }

    /** Same for a given account; logout uses it so the record does not outlive the session. */
    public func clearImportedState(userId: Int64): Unit {
        let path = this.storePath(userId)
        if (path.isEmpty()) {
            return
        }
        try {
            if (FileIo.access(path)) {
                FileIo.unlink(path)
            }
        } catch (e: Exception) {
            Hilog.info(0, "CjTelegram", "[DeviceContactsSync] clear failed: ${e}")
        }
    }

    private func stillAllowed(userId: Int64): Bool {
        return isDeviceContactsSyncEnabled() && getCurrentUserId() == userId
    }

    private func runSync(userId: Int64, reply: String): Unit {
        let lines = reply.split("\n")
        if (lines.size == 0 || lines[0] != "ok") {
            let status = if (lines.size > 0 && lines[0].size < 16) { lines[0] } else { "error" }
            Hilog.info(0, "CjTelegram", "[DeviceContactsSync] address book not readable: ${status}")
            return
        }
        // The setting or the account can change while the address book is being read.
        if (!this.stillAllowed(userId)) {
            return
        }

        // One entry per number; the first contact carrying a number wins.
        let order = ArrayList<String>()
        let current = HashMap<String, DeviceContactEntry>()
        for (i in 1..lines.size) {
            let fields = lines[i].split(SYNC_FIELD_SEPARATOR)
            if (fields.size < 3) {
                continue
            }
            let firstName = storeSafeName(fields[0])
            let lastName = storeSafeName(fields[1])
            for (j in 2..fields.size) {
                let phone = normalizeDevicePhone(fields[j])
                if (phone.isEmpty() || current.contains(phone)) {
                    continue
                }
                current.add(phone, DeviceContactEntry(phone, firstName, lastName))
                order.add(phone)
            }
        }

        let store = this.loadStore(userId)
        let now = syncNowSeconds()
        var storeChanged = false

        // Numbers removed from the address book are forgotten locally. As on iOS they
        // are not deleted on the server; "Delete Synced Contacts" does that.
        let gone = ArrayList<String>()
        for ((phone, _) in store) {
            if (!current.contains(phone)) {
                gone.add(phone)
            }
        }
        for (phone in gone) {
            store.remove(phone)
            storeChanged = true
        }

        // New numbers first, then renamed ones, then retries that are due.
        let added = ArrayList<String>()
        let renamed = ArrayList<String>()
        let retries = ArrayList<String>()
        for (phone in order) {
            let entry = current[phone]
            match (store.get(phone)) {
                case None => added.add(phone)
                case Some(record) =>
                    if (record.retryLater) {
                        if (record.timestamp + SYNC_RETRY_INTERVAL_SECONDS <= now) {
                            retries.add(phone)
                        }
                    } else if (record.firstName != entry.firstName || record.lastName != entry.lastName) {
                        renamed.add(phone)
                    }
            }
        }
        let candidates = ArrayList<String>()
        for (phone in added) { candidates.add(phone) }
        for (phone in renamed) { candidates.add(phone) }
        for (phone in retries) { candidates.add(phone) }

        if (candidates.isEmpty()) {
            if (storeChanged) {
                this.saveStore(userId, store)
            }
            Hilog.info(0, "CjTelegram", "[DeviceContactsSync] up to date, ${order.size} numbers in the address book")
            return
        }

        // A number that is already a Telegram contact under the same name needs no upload.
        let known = HashMap<String, ContactDisplayData>()
        for (contact in getRealContactService().getContacts()) {
            if (contact.phone.size > 0) {
                let digits = phoneDigits(contact.phone)
                if (!known.contains(digits)) {
                    known.add(digits, contact)
                }
            }
        }
        let pending = ArrayList<String>()
        for (phone in candidates) {
            let entry = current[phone]
            var alreadyContact = false
            match (known.get(phoneDigits(phone))) {
                case Some(contact) =>
                    if (contact.firstName == entry.firstName && contact.lastName == entry.lastName) {
                        alreadyContact = true
                    }
                case None => ()
            }
            if (alreadyContact) {
                store[phone] = ImportedContactRecord(entry.firstName, entry.lastName, false, now)
                storeChanged = true
            } else {
                pending.add(phone)
            }
        }

        var matchedUsers: Int64 = 0
        var uploaded: Int64 = 0
        var index: Int64 = 0
        let msgService = getRealMessageService()
        while (index < pending.size) {
            if (!this.stillAllowed(userId)) {
                Hilog.info(0, "CjTelegram", "[DeviceContactsSync] stopped: sync switched off or account changed")
                break
            }
            let end = if (index + SYNC_BATCH_SIZE < pending.size) { index + SYNC_BATCH_SIZE } else { pending.size }
            let req = ContactsImportContacts()
            for (k in index..end) {
                let entry = current[pending[k]]
                let input = InputPhoneContact()
                // client_id is the position inside this batch; retry_contacts refers to it.
                input.clientId = k - index
                input.phone = entry.phone
                input.firstName = entry.firstName
                input.lastName = entry.lastName
                req.contacts.add(input)
            }
            let responseData = getMTProtoClient().sendRequest(req.toBytes())
            if (responseData.size < 4) {
                // No reply at all (offline, connection not up yet): nothing is recorded,
                // so the next run sends these numbers again.
                Hilog.info(0, "CjTelegram", "[DeviceContactsSync] no reply, leaving ${pending.size - index} numbers for the next run")
                break
            }
            let accepted = TLDeserializer(responseData).readUInt32() == IMPORTED_CONTACTS_CONSTRUCTOR
            if (!accepted) {
                // RPC error (for example a flood wait): try this batch again in 24 hours
                // and leave the remaining ones for the next run.
                for (k in index..end) {
                    let entry = current[pending[k]]
                    store[entry.phone] = ImportedContactRecord(entry.firstName, entry.lastName, true, now)
                }
                storeChanged = true
                Hilog.info(0, "CjTelegram", "[DeviceContactsSync] batch of ${end - index} rejected, will retry later")
                break
            }
            let response = ContactsImportedContactsResponse.deserialize(responseData)
            let retryIds = HashSet<Int64>()
            for (id in response.retryContacts) {
                retryIds.add(id)
            }
            for (k in index..end) {
                let entry = current[pending[k]]
                let retryLater = retryIds.contains(k - index)
                store[entry.phone] = ImportedContactRecord(entry.firstName, entry.lastName, retryLater, now)
            }
            storeChanged = true
            for (user in response.users) {
                if (user.accessHash != 0) {
                    msgService.cacheUserAccessHash(user.id, user.accessHash)
                }
            }
            matchedUsers = matchedUsers + response.users.size
            uploaded = uploaded + (end - index)
            index = end
        }

        if (storeChanged) {
            this.saveStore(userId, store)
        }
        if (matchedUsers > 0) {
            setContactsNeedRefresh()
        }
        Hilog.info(0, "CjTelegram", "[DeviceContactsSync] done: ${order.size} numbers, ${uploaded} uploaded, ${matchedUsers} on Telegram")
    }

    // ── per-account record of what has been uploaded ──
    // One line per number: phone \t I|R \t timestamp \t firstName \t lastName

    private func storePath(userId: Int64): String {
        let dir = getAppFilesDir()
        if (dir.isEmpty() || userId == 0) {
            return ""
        }
        return dir + "/device_contacts_sync_${userId}.tsv"
    }

    private func loadStore(userId: Int64): HashMap<String, ImportedContactRecord> {
        let store = HashMap<String, ImportedContactRecord>()
        let path = this.storePath(userId)
        if (path.isEmpty()) {
            return store
        }
        try {
            if (!FileIo.access(path)) {
                return store
            }
            let st = FileIo.stat(path)
            if (st.size <= 0) {
                return store
            }
            let file = FileIo.open(path, mode: 0o0)
            let buf = Array<Byte>(Int64(st.size), repeat: 0)
            let n = FileIo.read(file.fd, buf)
            FileIo.close(file)
            if (n <= 0) {
                return store
            }
            let text = String.fromUtf8(Array<Byte>(n, { i: Int64 => buf[i] }))
            for (line in text.split("\n")) {
                let fields = line.split("\t")
                if (fields.size < 5 || fields[0].isEmpty()) {
                    continue
                }
                let timestamp = Int64.tryParse(fields[2]) ?? 0
                store[fields[0]] = ImportedContactRecord(fields[3], fields[4], fields[1] == "R", timestamp)
            }
        } catch (e: Exception) {
            Hilog.info(0, "CjTelegram", "[DeviceContactsSync] load failed: ${e}")
        }
        return store
    }

    private func saveStore(userId: Int64, store: HashMap<String, ImportedContactRecord>): Unit {
        let path = this.storePath(userId)
        if (path.isEmpty()) {
            return
        }
        let sb = StringBuilder()
        for ((phone, record) in store) {
            sb.append(phone)
            sb.append("\t")
            sb.append(if (record.retryLater) { "R" } else { "I" })
            sb.append("\t")
            sb.append(record.timestamp.toString())
            sb.append("\t")
            sb.append(record.firstName)
            sb.append("\t")
            sb.append(record.lastName)
            sb.append("\n")
        }
        try {
            let file = FileIo.open(path, mode: 0o1101)
            FileIo.write(file.fd, sb.toString().toArray())
            FileIo.close(file)
        } catch (e: Exception) {
            Hilog.info(0, "CjTelegram", "[DeviceContactsSync] save failed: ${e}")
        }
    }
}
