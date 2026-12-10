package de.ideenablage.ideenablage

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/** Startbildschirm-Widget „Neue Idee“: öffnet die App direkt mit einer leeren Schnell-Notiz. */
class QuickNoteWidget : AppWidgetProvider() {
    companion object {
        const val ACTION_QUICK_NOTE = "de.ideenablage.ideenablage.QUICK_NOTE"
    }

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = ACTION_QUICK_NOTE
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pi = PendingIntent.getActivity(
            context, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        for (id in ids) {
            val views = RemoteViews(context.packageName, R.layout.quick_note_widget)
            views.setOnClickPendingIntent(R.id.quick_note_root, pi)
            manager.updateAppWidget(id, views)
        }
    }
}
