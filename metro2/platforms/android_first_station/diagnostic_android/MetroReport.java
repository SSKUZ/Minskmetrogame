package by.sskuz.diagnostics;

import android.app.Activity;
import android.content.ClipData;
import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Intent;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.net.Uri;
import android.os.Build;
import android.os.ParcelFileDescriptor;
import android.os.PowerManager;
import android.provider.OpenableColumns;
import java.io.*;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;
import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

public final class MetroReport extends GodotPlugin {
    private static final String NAME = "MetroReport";
    private static final String MIME = "application/json";
    private static final int SAVE_REPORT = 7142;
    private static final String REPORT = "minsk-metro-diagnostics.json";
    private final ExecutorService io = Executors.newSingleThreadExecutor();
    private volatile String status = "";
    private volatile int thermalStatus = -1;

    public MetroReport(Godot godot) { super(godot); }
    @Override public String getPluginName() { return NAME; }
    @UsedByGodot public String report_status() { return status; }
    @UsedByGodot public int thermal_status() { return thermalStatus; }

    @UsedByGodot public void refresh_thermal_status() {
        Activity activity = getActivity();
        if (activity == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return;
        io.execute(() -> {
            try {
                PowerManager power = activity.getSystemService(PowerManager.class);
                thermalStatus = power == null ? -1 : power.getCurrentThermalStatus();
            } catch (RuntimeException unavailable) {
                thermalStatus = -1;
            }
        });
    }

    private static File report(Activity activity) {
        return new File(activity.getFilesDir(), REPORT);
    }
    @UsedByGodot public boolean send_report(String path, boolean save) {
        Activity activity = getActivity();
        if (activity == null) return false;
        synchronized (this) {
            if ("busy".equals(status)) return false;
            status = "busy";
        }
        io.execute(() -> {
            try {
                File source = new File(path).getCanonicalFile();
                if (!source.getPath().equals(report(activity).getCanonicalPath())) throw new IOException("invalid path");
                if (!source.isFile()) throw new IOException("missing file");
                activity.runOnUiThread(() -> {
                    try {
                        if (save) {
                            Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
                            intent.addCategory(Intent.CATEGORY_OPENABLE);
                            intent.setType(MIME);
                            intent.putExtra(Intent.EXTRA_TITLE, REPORT);
                            activity.startActivityForResult(intent, SAVE_REPORT);
                        } else {
                            Uri uri = Uri.parse("content://" + activity.getPackageName() + ".metroreport/" + REPORT);
                            Intent intent = new Intent(Intent.ACTION_SEND);
                            intent.setType(MIME);
                            intent.putExtra(Intent.EXTRA_STREAM, uri);
                            intent.setClipData(ClipData.newRawUri(REPORT, uri));
                            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                            activity.startActivity(Intent.createChooser(intent, "Поделиться диагностическим отчётом")
                                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION));
                            status = "chooser";
                        }
                    } catch (Exception ex) { status = "error"; }
                });
            } catch (IOException ex) { status = "error"; }
        });
        return true;
    }

    @Override public void onMainActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode != SAVE_REPORT) return;
        Activity activity = getActivity();
        if (activity == null || resultCode != Activity.RESULT_OK || data == null || data.getData() == null) {
            status = "cancelled";
            return;
        }
        Uri destination = data.getData();
        io.execute(() -> {
            try (InputStream input = new FileInputStream(report(activity));
                 OutputStream output = activity.getContentResolver().openOutputStream(destination, "w")) {
                if (output == null) throw new IOException("missing destination");
                byte[] buffer = new byte[32768];
                int size;
                while ((size = input.read(buffer)) != -1) output.write(buffer, 0, size);
                status = "saved";
            } catch (IOException | SecurityException ex) { status = "error"; }
        });
    }

    public static final class ReadOnly extends ContentProvider {
        @Override public boolean onCreate() { return true; }
        private File resolve(Uri uri) {
            if (!("/" + REPORT).equals(uri.getPath())) throw new IllegalArgumentException("Invalid report URI");
            return new File(getContext().getFilesDir(), REPORT);
        }
        @Override public String getType(Uri uri) { resolve(uri); return MIME; }
        @Override public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
            if (!"r".equals(mode)) throw new FileNotFoundException("Read only");
            return ParcelFileDescriptor.open(resolve(uri), ParcelFileDescriptor.MODE_READ_ONLY);
        }
        @Override public Cursor query(Uri uri, String[] projection, String sel, String[] args, String order) {
            File file = resolve(uri);
            String[] columns = projection != null ? projection : new String[]{OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE};
            Object[] row = new Object[columns.length];
            for (int i = 0; i < columns.length; ++i) {
                if (OpenableColumns.DISPLAY_NAME.equals(columns[i])) row[i] = REPORT;
                if (OpenableColumns.SIZE.equals(columns[i])) row[i] = file.length();
            }
            MatrixCursor cursor = new MatrixCursor(columns);
            cursor.addRow(row);
            return cursor;
        }
        @Override public Uri insert(Uri uri, ContentValues vals) { throw new UnsupportedOperationException(); }
        @Override public int delete(Uri uri, String sel, String[] args) { throw new UnsupportedOperationException(); }
        @Override public int update(Uri uri, ContentValues vals, String sel, String[] args) { throw new UnsupportedOperationException(); }
    }
}
