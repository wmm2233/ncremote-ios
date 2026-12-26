package com.wmm.ncremote;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public class MediaActionReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        String action = intent == null ? "" : intent.getAction();
        if ("com.wmm.ncremote.MEDIA_TOGGLE".equals(action)) MainActivity.mediaAction("toggle");
        else if ("com.wmm.ncremote.MEDIA_NEXT".equals(action)) MainActivity.mediaAction("next");
        else if ("com.wmm.ncremote.MEDIA_PREV".equals(action)) MainActivity.mediaAction("prev");
    }
}
