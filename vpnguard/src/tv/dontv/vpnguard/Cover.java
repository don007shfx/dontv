package tv.dontv.vpnguard;

import android.accessibilityservice.AccessibilityService;
import android.content.Context;
import android.graphics.PixelFormat;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.WindowManager;
import android.widget.LinearLayout;
import android.widget.TextView;

/** The full-screen message shown while the VPN changes hands. It takes the remote's keys. */
final class Cover {
    interface Keys { void ok(); void back(); }

    private final AccessibilityService service;
    private final WindowManager windows;
    private View shown;
    private TextView title;
    private TextView hint;

    Cover(AccessibilityService s) {
        service = s;
        windows = (WindowManager) s.getSystemService(Context.WINDOW_SERVICE);
    }

    boolean isShown() { return shown != null; }

    void show(int titleId, int hintId, final Keys keys) {
        if (shown == null) {
            LinearLayout box = new LinearLayout(service) {
                @Override public boolean dispatchKeyEvent(KeyEvent e) {
                    int k = e.getKeyCode();
                    if (e.getAction() == KeyEvent.ACTION_UP && !e.isCanceled()) {
                        if (k == KeyEvent.KEYCODE_BACK) keys.back();
                        else if (k == KeyEvent.KEYCODE_DPAD_CENTER || k == KeyEvent.KEYCODE_ENTER) keys.ok();
                    }
                    return true;
                }
            };
            box.setOrientation(LinearLayout.VERTICAL);
            box.setGravity(Gravity.CENTER);
            box.setBackgroundColor(0xFF101318);
            box.setFocusableInTouchMode(true);
            title = text(30, 0xFFFFFFFF);
            hint = text(17, 0xFFA9B2C0);
            hint.setPadding(0, 32, 0, 0);
            box.addView(title);
            box.addView(hint);
            WindowManager.LayoutParams p = new WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                    // Not touchable: Android does not report windows behind a touchable one, and
                    // Filter.pressRestart has to find the filter's. The remote's keys still come here.
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
                    PixelFormat.OPAQUE);
            windows.addView(box, p);
            box.requestFocus();
            shown = box;
        }
        title.setText(titleId);
        hint.setText(hintId == 0 ? "" : service.getString(hintId));
    }

    void hide() {
        if (shown == null) return;
        windows.removeView(shown);
        shown = null;
    }

    private TextView text(int sp, int color) {
        TextView t = new TextView(service);
        t.setTextSize(sp);
        t.setTextColor(color);
        t.setGravity(Gravity.CENTER);
        return t;
    }
}
