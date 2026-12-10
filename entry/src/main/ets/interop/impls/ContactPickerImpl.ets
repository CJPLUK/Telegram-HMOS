// Permission-free system contact picker for normal HarmonyOS applications.
// API 10+ selectContacts presents system-owned UI and returns only contacts
// explicitly selected by the user.
import { registerArkFunc } from 'libohos_app_cangjie_entry.so';
import { InteropMethod } from '../InteropContract';
import contact from '@ohos.contact';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

class MultiContactSelectionOptions implements contact.ContactSelectionOptions {
  isMultiSelect: boolean = true;
}

class PickedContact {
  displayName: string = '';
  firstName: string = '';
  lastName: string = '';
  phoneNumber: string = '';
}

class ContactPickerResponse {
  ok: boolean = false;
  status: string = 'error';
  contacts: Array<PickedContact> = [];
}

// Wire format of QUERY_DEVICE_CONTACTS. The reply is plain text, not JSON: an
// address book can hold thousands of entries with arbitrary characters, and the
// Cangjie side has only a simplified JSON reader. Line 1 is the status
// ('ok' | 'denied' | 'error'); every further line is one contact,
// "firstName<US>lastName<US>phone<US>phone...", fields separated by U+001F.
const CONTACT_FIELD_SEPARATOR: string = '\u001f';

function contactField(value: string): string {
  // Keep the two separators out of the data.
  return value.replace(new RegExp('[\\u001f\\r\\n]', 'g'), ' ').trim();
}

interface AddContactArgs {
  firstName?: string;
  lastName?: string;
  phoneNumber?: string;
}

export function registerContactPicker(): void {
  registerArkFunc(InteropMethod.PICK_CONTACTS, (_argJson: string, onResult: (r: string) => void): void => {
    const options: MultiContactSelectionOptions = new MultiContactSelectionOptions();
    contact.selectContacts(options).then((contacts: Array<contact.Contact>): void => {
      const response: ContactPickerResponse = new ContactPickerResponse();
      response.ok = true;
      response.status = contacts.length === 0 ? 'cancelled' : 'picked';

      for (let i: number = 0; i < contacts.length; i++) {
        const source: contact.Contact = contacts[i];
        const picked: PickedContact = new PickedContact();
        if (source.name !== undefined) {
          picked.displayName = source.name.fullName;
          picked.firstName = source.name.givenName ?? '';
          picked.lastName = source.name.familyName ?? '';
        }
        if (source.phoneNumbers !== undefined && source.phoneNumbers.length > 0) {
          picked.phoneNumber = source.phoneNumbers[0].phoneNumber;
        }
        if (picked.displayName.length === 0) {
          picked.displayName = picked.phoneNumber;
        }
        if (picked.phoneNumber.length > 0) {
          response.contacts.push(picked);
        }
      }
      onResult(JSON.stringify(response));
    }).catch((): void => {
      onResult(JSON.stringify(new ContactPickerResponse()));
    });
  });

  // Re-ask for the contacts permission after the user has declined it once.
  // requestPermissionsFromUser shows nothing in that state; this call presents the
  // system's permission sheet inside the app, so the user does not have to leave
  // for the Settings app. Reply: 'granted' | 'denied' | 'error' (sheet unavailable).
  registerArkFunc(InteropMethod.CONTACTS_PERMISSION_ON_SETTING,
    (_argJson: string, onResult: (r: string) => void): void => {
      try {
        const context = globalThis.abilityContext as common.UIAbilityContext;
        const perms: Array<Permissions> = ['ohos.permission.READ_CONTACTS'];
        abilityAccessCtrl.createAtManager().requestPermissionOnSetting(context, perms)
          .then((statuses: Array<abilityAccessCtrl.GrantStatus>): void => {
            const granted: boolean = statuses.length > 0 &&
              statuses[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
            onResult(granted ? 'granted' : 'denied');
          })
          .catch((e: BusinessError): void => {
            hilog.warn(0, 'CjTelegram', '[ContactPicker] requestPermissionOnSetting failed, code=%{public}d message=%{public}s',
              e.code, e.message);
            onResult('error');
          });
      } catch (e) {
        const be: BusinessError = e as BusinessError;
        hilog.warn(0, 'CjTelegram', '[ContactPicker] requestPermissionOnSetting threw, code=%{public}d message=%{public}s',
          be.code, be.message);
        onResult('error');
      }
    });

  // Whole address book, for contact sync (the iOS counterpart is
  // DeviceContactDataManager reading CNContactStore). Unlike the picker above
  // this needs ohos.permission.READ_CONTACTS; the caller checks the grant and
  // the user's "Sync Contacts" setting before asking.
  registerArkFunc(InteropMethod.QUERY_DEVICE_CONTACTS, (_argJson: string, onResult: (r: string) => void): void => {
    try {
      const context = globalThis.abilityContext as common.UIAbilityContext;
      // Only the name and the phone numbers are read; nothing else is requested.
      // (An object literal, as for contact.Name below: the SDK class has no
      // constructor at run time, "new contact.ContactAttributes()" throws.)
      const attrs: contact.ContactAttributes = {
        attributes: [contact.Attribute.ATTR_NAME, contact.Attribute.ATTR_PHONE]
      };
      contact.queryContacts(context, attrs, (err: BusinessError, contacts: Array<contact.Contact>): void => {
        if (err) {
          hilog.error(0x0000, 'ContactPicker', 'queryContacts failed, code=%{public}d', err.code);
          onResult(err.code === 201 ? 'denied' : 'error');
          return;
        }
        const lines: Array<string> = ['ok'];
        for (let i: number = 0; i < contacts.length; i++) {
          const source: contact.Contact = contacts[i];
          if (source.phoneNumbers === undefined || source.phoneNumbers.length === 0) {
            continue;
          }
          let firstName: string = '';
          let lastName: string = '';
          if (source.name !== undefined) {
            firstName = contactField(source.name.givenName ?? '');
            lastName = contactField(source.name.familyName ?? '');
            // Contacts typed as one string carry only fullName.
            if (firstName.length === 0 && lastName.length === 0) {
              firstName = contactField(source.name.fullName ?? '');
            }
          }
          const fields: Array<string> = [firstName, lastName];
          for (let j: number = 0; j < source.phoneNumbers.length; j++) {
            const phone: string = contactField(source.phoneNumbers[j].phoneNumber ?? '');
            if (phone.length > 0) {
              fields.push(phone);
            }
          }
          if (fields.length > 2) {
            lines.push(fields.join(CONTACT_FIELD_SEPARATOR));
          }
        }
        hilog.info(0x0000, 'ContactPicker', 'queryContacts: %{public}d contacts with a phone number',
          lines.length - 1);
        onResult(lines.join('\n'));
      });
    } catch (e) {
      const be = e as BusinessError;
      hilog.error(0x0000, 'ContactPicker', 'queryContacts threw, code=%{public}d, message=%{public}s',
        be.code, be.message);
      onResult(be.code === 201 ? 'denied' : 'error');
    }
  });

  registerArkFunc(InteropMethod.ADD_CONTACT_VIA_UI, (argJson: string, onResult: (r: string) => void): void => {
    let setupStage: string = 'parse';
    try {
      const args: AddContactArgs = JSON.parse(argJson) as AddContactArgs;
      const firstName: string = typeof args.firstName === 'string' ? args.firstName : '';
      const lastName: string = typeof args.lastName === 'string' ? args.lastName : '';
      const phoneNumber: string = typeof args.phoneNumber === 'string' ? args.phoneNumber : '';
      if (phoneNumber.length === 0) {
        onResult('{"ok":false,"status":"invalid"}');
        return;
      }

      setupStage = 'contact';
      const newContact: contact.Contact = new contact.Contact();
      setupStage = 'name';
      const name: contact.Name = {
        givenName: firstName,
        familyName: lastName,
        fullName: (firstName + ' ' + lastName).trim()
      };
      newContact.name = name;

      setupStage = 'phone';
      const number: contact.PhoneNumber = {
        phoneNumber: phoneNumber,
        labelId: contact.PhoneNumber.NUM_MOBILE
      };
      newContact.phoneNumbers = [number];

      // Interop callbacks do not run inside an ArkUI component scope. Calling
      // getContext() here can itself throw before a fallback is evaluated, so
      // use the UIAbilityContext retained by EntryAbility during onCreate.
      setupStage = 'context';
      const context = globalThis.abilityContext as common.UIAbilityContext;
      setupStage = 'launch';
      contact.addContactViaUI(context, newContact).then((contactId: number): void => {
        if (contactId === contact.Contact.INVALID_CONTACT_ID) {
          onResult('{"ok":false,"status":"cancelled"}');
        } else {
          onResult('{"ok":true,"status":"saved"}');
        }
      }).catch((e: Error): void => {
        hilog.error(
          0x0000,
          'ContactPicker',
          'addContactViaUI failed: %{public}s',
          JSON.stringify(e) ?? ''
        );
        onResult('{"ok":false,"status":"cancelled"}');
      });
    } catch (e) {
      const be = e as BusinessError;
      hilog.error(
        0x0000,
        'ContactPicker',
        'addContactViaUI setup failed at %{public}s, code=%{public}d, message=%{public}s',
        setupStage,
        be.code,
        be.message
      );
      onResult('{"ok":false,"status":"error"}');
    }
  });
}
