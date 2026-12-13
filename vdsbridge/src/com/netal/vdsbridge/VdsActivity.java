package com.netal.vdsbridge;

import android.app.Activity;
import android.os.Bundle;

/**
 * 透明 Activity：唯一职责是用"前台应用"身份完成 bindService。
 * Android 8+ 后台进程 bindService 到别的应用的服务会直接返回 false（实测过），
 * 所以由它来 bind，绑完立刻退出，轮询和 HTTP 都跑在 VdsService 里。
 */
public class VdsActivity extends Activity {
    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        VdsCore.log("activity 负责绑定（前台身份）");
        VdsCore.bind(this);
        finish();
    }
}
