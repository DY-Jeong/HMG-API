package hmgapi.mod.usbwifi;

import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.hardware.usb.UsbDevice;
import android.hardware.usb.UsbManager;
import hmgapi.hook.Hooks;
import hmgapi.hook.LoadedApp;
import hmgapi.hook.MethodHook;
import hmgapi.hook.ModContext;
import hmgapi.hook.ModEntry;

public final class UsbWifiHook extends ModEntry {
    // Same exact VID:PID pairs as usbguard, never a whole vendor or USB class.
    private static boolean supported(int vid, int pid) {
        switch ((vid << 16) | pid) {
            case 0x0bdab82c: case 0x0bdab812: case 0x0bdab81a: case 0x0bdab820: case 0x0bdab82b:
            case 0x08469055: case 0x0b051841: case 0x0b05184c: case 0x13b10043: case 0x2001331c:
            case 0x2001331e: case 0x2001331f: case 0x23570115: case 0x2357012d: case 0x2357012e:
            case 0x23570138: case 0x7392b822: case 0x7392c822: case 0x20f4808a: case 0x13b10045:
                return true;
            default: return false;
        }
    }

    private static MethodHook filter(final ModContext mod, final int arg, final Object result) {
        return new MethodHook() {
            @Override protected void beforeHookedMethod(Param p) {
                Intent intent = (Intent) p.args[arg];
                if (intent == null) return;
                Object extra;
                try {
                    extra = intent.getParcelableExtra(UsbManager.EXTRA_DEVICE);
                } catch (RuntimeException malformedExtras) {
                    return; // Cannot positively identify the adapter: let the stock app decide.
                }
                if (!(extra instanceof UsbDevice)) return;
                UsbDevice dev = (UsbDevice) extra;
                if (!supported(dev.getVendorId(), dev.getProductId())) return;
                p.setResult(result);
                mod.log("Skipped USB Wi-Fi adapter " + Integer.toHexString(dev.getVendorId()) + ":"
                        + Integer.toHexString(dev.getProductId()) + " in " + p.method.getName());
            }
        };
    }

    @Override public void appLoaded(ModContext mod, LoadedApp app) {
        if (!"com.google.android.projection.sink".equals(app.packageName)) return;
        String pkg = "com.google.android.projection.service.";
        Hooks.findAndHookMethod(pkg + "StartReceiver", app.classLoader, "onReceive",
                Context.class, Intent.class, filter(mod, 1, null));
        Hooks.findAndHookMethod(pkg + "GalReceiverService", app.classLoader, "onStartCommand",
                Intent.class, int.class, int.class, filter(mod, 0, Service.START_NOT_STICKY));
    }
}
