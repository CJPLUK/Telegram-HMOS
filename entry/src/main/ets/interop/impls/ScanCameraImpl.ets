// 扫码页的相机取景 + 实时识别（@kit.ScanKit customScan）。
//
// 取景画面由 ets/pages/QrScannerPage.ets 壳里的 XComponent 承载，垫在仓颉页下方；
// 仓颉页背景透明，只画扫描框和按钮。此前的做法是仓颉侧用 ImageReceiver 逐帧取 JPEG
// 再送来解码：屏幕上没有任何相机画面，而且按帧率往主线程堆解码任务会把页面卡死。
// customScan 把预览直接渲到 surface，识别在系统侧完成，两个问题一起消失。
//
//   scan.cameraStart     仓颉 → ArkTS：{} → {ok, error?}    相机权限已授予后调用；surface 未就绪时等它
//   scan.cameraNextCode  仓颉 → ArkTS：{} → 'ok\n<内容>' | 'stopped'   挂起到下一次识别结果。
//                        纯文本而非 JSON：二维码内容原样交付，不依赖仓颉侧的简易 JSON 取值
//   scan.cameraStop      仓颉 → ArkTS：{} → {}              离开页面
//   scan.cameraTorch     仓颉 → ArkTS：{on} → {ok, on}      手电筒
import { registerArkFunc } from 'libohos_app_cangjie_entry.so';
import { InteropMethod } from '../InteropContract';
import { customScan, scanBarcode, scanCore } from '@kit.ScanKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

type Reply = (r: string) => void;

interface TorchArgs {
  on: boolean;
}

const TAG: string = 'CjTelegram';

let gSurfaceId: string = '';
let gViewWidth: number = 0;
let gViewHeight: number = 0;
// 仓颉页要求开相机（权限已过）。壳页转后台时相机会停，但这个意愿保留，回前台再开。
let gWanted: boolean = false;
// 壳页当前可见。
let gVisible: boolean = true;
// customScan.start 已发出且尚未 stop。
let gRunning: boolean = false;
// 已有一个结果交给仓颉；下一次取结果前要 rescan。
let gDelivered: boolean = false;
// 识别到了但仓颉还没来取的结果。
let gQueuedCode: string = '';
let gStartWaiter: Reply | null = null;
let gCodeWaiter: Reply | null = null;
// stop/release 是异步的；紧接着的 start 必须排在它们后面，否则相机还没释放就再次初始化会失败。
let gTeardown: Promise<void> = Promise.resolve();

function errText(e: Object | null | undefined): string {
  const be: BusinessError = e as BusinessError;
  return `code=${be?.code} message=${be?.message}`;
}

function replyStart(ok: boolean, error: string): void {
  const w: Reply | null = gStartWaiter;
  gStartWaiter = null;
  if (w !== null) {
    w(JSON.stringify({ ok: ok, error: error }));
  }
}

function replyCode(ok: boolean, code: string): void {
  const w: Reply | null = gCodeWaiter;
  gCodeWaiter = null;
  if (w !== null) {
    w(ok ? 'ok\n' + code : 'stopped');
  }
}

function onScanResult(err: BusinessError, results: Array<scanBarcode.ScanResult>): void {
  if (err && err.code) {
    hilog.error(0, TAG, '[ScanCamera] scan callback error, %{public}s', errText(err));
    return;
  }
  if (!gRunning) {
    return;
  }
  let code: string = '';
  if (results && results.length > 0 && typeof results[0].originalValue === 'string') {
    code = results[0].originalValue;
  }
  if (code.length === 0) {
    // 空结果：继续扫
    try {
      customScan.rescan();
    } catch (e) {
      hilog.warn(0, TAG, '[ScanCamera] rescan failed, %{public}s', errText(e as BusinessError));
    }
    return;
  }
  hilog.info(0, TAG, '[ScanCamera] code detected, length=%{public}d', code.length);
  if (gCodeWaiter !== null) {
    gDelivered = true;
    replyCode(true, code);
  } else {
    gQueuedCode = code;
  }
}

function startIfReady(): void {
  if (!gWanted || !gVisible || gRunning || gSurfaceId.length === 0) {
    return;
  }
  const surfaceId: string = gSurfaceId;
  gRunning = true;
  gDelivered = false;
  gQueuedCode = '';
  gTeardown.then((): void => {
    if (!gRunning || surfaceId !== gSurfaceId) {
      // 排队期间页面已经离开或 surface 已换
      return;
    }
    try {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableMultiMode: false,
        enableAlbum: false
      };
      customScan.init(options);
      const view: customScan.ViewControl = {
        width: gViewWidth,
        height: gViewHeight,
        surfaceId: surfaceId
      };
      customScan.start(view, onScanResult);
      hilog.info(0, TAG, '[ScanCamera] started, view=%{public}dx%{public}d',
        Math.round(gViewWidth), Math.round(gViewHeight));
      replyStart(true, '');
    } catch (e) {
      const text: string = errText(e as BusinessError);
      hilog.error(0, TAG, '[ScanCamera] start failed, %{public}s', text);
      gRunning = false;
      gWanted = false;
      customScan.release().catch((): void => {});
      replyStart(false, text);
      replyCode(false, '');
    }
  });
}

function stopCamera(): void {
  if (!gRunning) {
    return;
  }
  gRunning = false;
  gTeardown = gTeardown
    .then((): Promise<void> => customScan.stop())
    .catch((e: BusinessError): void => {
      hilog.warn(0, TAG, '[ScanCamera] stop failed, %{public}s', errText(e));
    })
    .then((): Promise<void> => customScan.release())
    .catch((e: BusinessError): void => {
      hilog.warn(0, TAG, '[ScanCamera] release failed, %{public}s', errText(e));
    });
}

// ── 壳页（QrScannerPage.ets）调用 ──

export function publishScanSurface(surfaceId: string, widthVp: number, heightVp: number): void {
  gSurfaceId = surfaceId;
  gViewWidth = widthVp;
  gViewHeight = heightVp;
  startIfReady();
}

export function setScanPageVisible(visible: boolean): void {
  gVisible = visible;
  if (visible) {
    startIfReady();
  } else {
    stopCamera();
  }
}

export function clearScanSurface(): void {
  stopCamera();
  gWanted = false;
  gVisible = true;
  gSurfaceId = '';
  replyStart(false, 'closed');
  replyCode(false, '');
}

// ── 仓颉页调用 ──

export function registerScanCamera(): void {
  registerArkFunc(InteropMethod.SCAN_CAMERA_START, (_arg: string, onResult: Reply): void => {
    replyStart(false, 'superseded');
    gWanted = true;
    if (gRunning) {
      onResult(JSON.stringify({ ok: true, error: '' }));
      return;
    }
    gStartWaiter = onResult;
    startIfReady();
  });

  registerArkFunc(InteropMethod.SCAN_CAMERA_NEXT_CODE, (_arg: string, onResult: Reply): void => {
    replyCode(false, '');
    if (!gWanted) {
      onResult('stopped');
      return;
    }
    gCodeWaiter = onResult;
    if (gQueuedCode.length > 0) {
      const code: string = gQueuedCode;
      gQueuedCode = '';
      gDelivered = true;
      replyCode(true, code);
      return;
    }
    if (gDelivered && gRunning) {
      gDelivered = false;
      try {
        customScan.rescan();
      } catch (e) {
        hilog.warn(0, TAG, '[ScanCamera] rescan failed, %{public}s', errText(e as BusinessError));
      }
    }
  });

  registerArkFunc(InteropMethod.SCAN_CAMERA_STOP, (_arg: string, onResult: Reply): void => {
    stopCamera();
    gWanted = false;
    replyStart(false, 'stopped');
    replyCode(false, '');
    onResult('{}');
  });

  registerArkFunc(InteropMethod.SCAN_CAMERA_TORCH, (arg: string, onResult: Reply): void => {
    try {
      const a: TorchArgs = JSON.parse(arg) as TorchArgs;
      if (!gRunning) {
        onResult(JSON.stringify({ ok: false, on: false }));
        return;
      }
      if (a.on === true) {
        customScan.openFlashLight();
      } else {
        customScan.closeFlashLight();
      }
      onResult(JSON.stringify({ ok: true, on: customScan.getFlashLightStatus() }));
    } catch (e) {
      hilog.warn(0, TAG, '[ScanCamera] torch failed, %{public}s', errText(e as BusinessError));
      onResult(JSON.stringify({ ok: false, on: false }));
    }
  });
}
