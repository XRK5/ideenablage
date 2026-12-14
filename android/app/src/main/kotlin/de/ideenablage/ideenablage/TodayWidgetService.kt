package de.ideenablage.ideenablage

import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import android.widget.RemoteViewsService

/** Liefert die Zeilen der scrollbaren Liste im Widget „Heute“. */
class TodayWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory = Factory(applicationContext)

    private class Factory(private val context: Context) : RemoteViewsFactory {
        private var rows: List<TodayWidget.Row> = emptyList()

        override fun onCreate() {}
        override fun onDataSetChanged() {
            rows = TodayWidget.content(context).rows
        }
        override fun onDestroy() {}
        override fun getCount(): Int = rows.size
        override fun getViewAt(position: Int): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.today_widget_item)
            val row = rows.getOrNull(position) ?: return views
            views.setTextViewText(R.id.today_title, row.title)
            views.setTextViewText(R.id.today_sub, row.sub)
            views.setInt(R.id.today_bar, "setBackgroundColor", row.color)
            views.setOnClickFillInIntent(
                R.id.today_item,
                Intent().putExtra(TodayWidget.EXTRA_DAY, row.day),
            )
            return views
        }
        override fun getLoadingView(): RemoteViews? = null
        override fun getViewTypeCount(): Int = 1
        override fun getItemId(position: Int): Long = position.toLong()
        override fun hasStableIds(): Boolean = false
    }
}
