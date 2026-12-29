package io.github.ditautoimport.remote;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.view.View;

/** Simple peak meter bar (0..1 linear amplitude). Turns red at >= 0.98. */
public class LevelMeterView extends View {
    private float peak = 0f;
    private final Paint bg = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint fg = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF rect = new RectF();

    public LevelMeterView(Context context) {
        super(context);
        bg.setColor(0xFF2C303A);
        setMinimumHeight((int) (8 * getResources().getDisplayMetrics().density));
    }

    public void setPeak(float v) {
        peak = Math.max(0f, Math.min(1.2f, v));
        invalidate();
    }

    @Override
    protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        rect.set(0, 0, getWidth(), getHeight());
        canvas.drawRoundRect(rect, getHeight() / 2f, getHeight() / 2f, bg);
        float ratio = Math.min(1f, peak / 1.0f);
        if (ratio > 0f) {
            fg.setColor(peak >= 0.98f ? 0xFFE53935 : peak >= 0.8f ? 0xFFF0A93B : 0xFF43B583);
            rect.set(0, 0, getWidth() * ratio, getHeight());
            canvas.drawRoundRect(rect, getHeight() / 2f, getHeight() / 2f, fg);
        }
    }
}
