#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <gio/gdesktopappinfo.h>
#include <gtk-layer-shell.h>
#include <gtk/gtk.h>
#include <json-glib/json-glib.h>
#include <locale.h>
#include <pango/pango.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#define TMUX_BIN "/usr/bin/tmux"
#define HYPRCTL_BIN "/usr/bin/hyprctl"
#define GHOSTTY_BIN "/usr/bin/ghostty"
#define NOTIFY_BIN "/usr/bin/notify-send"
#define NORDVPN_BIN "/usr/bin/nordvpn"
#define CSS_PATH "/home/mobe/.config/picker/style.css"

static GRegex *ansi_re;
static GRegex *control_re;
static GRegex *space_re;
static GRegex *image_re;
static GRegex *prompt_timestamp_re;

static void init_regexes(void) {
    if (ansi_re) {
        return;
    }
    ansi_re = g_regex_new("\\x1b\\[[0-?]*[ -/]*[@-~]", 0, 0, NULL);
    control_re = g_regex_new("[\\x00-\\x1f\\x7f]", 0, 0, NULL);
    space_re = g_regex_new("\\s+", G_REGEX_OPTIMIZE, 0, NULL);
    image_re = g_regex_new("\\[Image:\\s*[^\\]]+\\]", 0, 0, NULL);
    prompt_timestamp_re = g_regex_new("^\\[\\d{2}:\\d{2}:\\d{2}\\] \\[.*\\] ", 0, 0, NULL);
}

static char *truncate_utf8(const char *text, int limit) {
    if (limit <= 0) {
        return g_strdup(text ? text : "");
    }
    if (g_utf8_strlen(text, -1) <= limit) {
        return g_strdup(text);
    }
    const char *end = g_utf8_offset_to_pointer(text, limit - 1);
    GString *out = g_string_new_len(text, end - text);
    g_string_append(out, "…");
    return g_string_free(out, FALSE);
}

static char *strip_markdown(const char *text) {
    GString *out = g_string_new(NULL);
    for (const char *p = text; p && *p;) {
        if (*p == '`') {
            p++;
            continue;
        }
        if (p[0] == '*' && p[1] == '*') {
            p += 2;
            continue;
        }
        g_string_append_c(out, *p++);
    }
    return g_string_free(out, FALSE);
}

static char *clean_text(const char *input, int limit, gboolean markdown) {
    init_regexes();
    char *valid = g_utf8_make_valid(input ? input : "", -1);
    char *noansi = g_regex_replace_literal(ansi_re, valid, -1, 0, "", 0, NULL);
    char *noctrl = g_regex_replace_literal(control_re, noansi, -1, 0, " ", 0, NULL);
    char *collapsed = g_regex_replace_literal(space_re, noctrl, -1, 0, " ", 0, NULL);
    g_strstrip(collapsed);
    g_free(valid);
    g_free(noansi);
    g_free(noctrl);
    if (markdown) {
        char *stripped = strip_markdown(collapsed);
        g_free(collapsed);
        collapsed = clean_text(stripped, limit, FALSE);
        g_free(stripped);
        return collapsed;
    }
    char *result = truncate_utf8(collapsed, limit);
    g_free(collapsed);
    return result;
}

/* -------------------------------------------------------------------------- */
/* Item model                                                                  */
/* -------------------------------------------------------------------------- */

typedef void (*PickerActionFn)(gpointer data);
typedef char *(*PickerDetailLoader)(gpointer data);

typedef struct {
    char *label;
    char *text;
    PickerDetailLoader loader;
    gpointer data;
    GDestroyNotify destroy;
    gboolean loaded;
} PickerDetail;

typedef struct {
    char *label;
    PickerActionFn callback;
    gpointer data;
    GDestroyNotify destroy;
} PickerAction;

typedef struct {
    char *id;
    char *title;
    char *meta;
    char *search_text;
    GPtrArray *details;
    GPtrArray *actions;
    PickerActionFn default_action;
    gpointer default_data;
    GDestroyNotify default_destroy;
    char *icon;
} PickerItem;

typedef struct {
    const char *name;
    const char *title;
    const char *placeholder;
    const char *badge;
    int width;
    int height;
    GPtrArray *(*load_items)(const char *sort_key);
} PickerProvider;

static void picker_detail_free(gpointer data) {
    PickerDetail *detail = data;
    if (!detail) {
        return;
    }
    if (detail->destroy && detail->data) {
        detail->destroy(detail->data);
    }
    g_free(detail->label);
    g_free(detail->text);
    g_free(detail);
}

static void picker_action_free(gpointer data) {
    PickerAction *action = data;
    if (!action) {
        return;
    }
    if (action->destroy && action->data) {
        action->destroy(action->data);
    }
    g_free(action->label);
    g_free(action);
}

static void picker_item_free(gpointer data) {
    PickerItem *item = data;
    if (!item) {
        return;
    }
    g_free(item->id);
    g_free(item->title);
    g_free(item->meta);
    g_free(item->search_text);
    g_free(item->icon);
    if (item->details) {
        g_ptr_array_unref(item->details);
    }
    if (item->actions) {
        g_ptr_array_unref(item->actions);
    }
    if (item->default_destroy && item->default_data) {
        item->default_destroy(item->default_data);
    }
    g_free(item);
}

static PickerItem *picker_item_new(void) {
    PickerItem *item = g_new0(PickerItem, 1);
    item->details = g_ptr_array_new_with_free_func(picker_detail_free);
    item->actions = g_ptr_array_new_with_free_func(picker_action_free);
    return item;
}

static void picker_item_set_strings(PickerItem *item, const char *id,
                                    const char *title, const char *meta,
                                    const char *search_text) {
    item->id = g_strdup(id ? id : "");
    item->title = g_strdup(title ? title : "");
    item->meta = g_strdup(meta ? meta : "");
    item->search_text = g_strdup(search_text ? search_text : "");
}

static void picker_item_add_detail(PickerItem *item, const char *label,
                                   const char *text) {
    if (!label || !*label || !text || !*text) {
        return;
    }
    PickerDetail *detail = g_new0(PickerDetail, 1);
    detail->label = g_strdup(label);
    detail->text = g_strdup(text);
    detail->loaded = TRUE;
    g_ptr_array_add(item->details, detail);
}

static void picker_item_add_lazy_detail(PickerItem *item, const char *label,
                                        PickerDetailLoader loader,
                                        gpointer data,
                                        GDestroyNotify destroy) {
    if (!label || !*label || !loader) {
        return;
    }
    PickerDetail *detail = g_new0(PickerDetail, 1);
    detail->label = g_strdup(label);
    detail->loader = loader;
    detail->data = data;
    detail->destroy = destroy;
    g_ptr_array_add(item->details, detail);
}

static void picker_item_add_action(PickerItem *item, const char *label,
                                   PickerActionFn callback, gpointer data,
                                   GDestroyNotify destroy) {
    if (!label || !*label || !callback) {
        if (destroy && data) {
            destroy(data);
        }
        return;
    }
    PickerAction *action = g_new0(PickerAction, 1);
    action->label = g_strdup(label);
    action->callback = callback;
    action->data = data;
    action->destroy = destroy;
    g_ptr_array_add(item->actions, action);
}

static char *item_search_raw(PickerItem *item) {
    GString *out = g_string_new(NULL);
    if (item->title) {
        g_string_append(out, item->title);
    }
    if (item->meta) {
        g_string_append_c(out, '\n');
        g_string_append(out, item->meta);
    }
    if (item->search_text) {
        g_string_append_c(out, '\n');
        g_string_append(out, item->search_text);
    }
    for (guint i = 0; i < item->details->len; i++) {
        PickerDetail *detail = g_ptr_array_index(item->details, i);
        g_string_append_c(out, '\n');
        g_string_append(out, detail->label);
        if (detail->text) {
            g_string_append_c(out, '\n');
            g_string_append(out, detail->text);
        }
    }
    for (guint i = 0; i < item->actions->len; i++) {
        PickerAction *action = g_ptr_array_index(item->actions, i);
        g_string_append_c(out, '\n');
        g_string_append(out, action->label);
    }
    return g_string_free(out, FALSE);
}

static char *item_search_folded(PickerItem *item) {
    char *raw = item_search_raw(item);
    char *folded = g_utf8_casefold(raw, -1);
    g_free(raw);
    return folded;
}

/* -------------------------------------------------------------------------- */
/* Process and text helpers                                                    */
/* -------------------------------------------------------------------------- */

static char *run_capture(const char *const argv[], gboolean *ok_out) {
    GError *error = NULL;
    gchar *out = NULL;
    gchar *err = NULL;
    gint status = 0;
    gboolean ok = g_spawn_sync(NULL, (gchar **)argv, NULL, 0, NULL, NULL, &out,
                               &err, &status, &error);
    if (!ok) {
        g_clear_error(&error);
        g_free(out);
        g_free(err);
        if (ok_out) {
            *ok_out = FALSE;
        }
        return g_strdup("");
    }
    GError *check_error = NULL;
    gboolean success = g_spawn_check_wait_status(status, &check_error);
    g_clear_error(&check_error);
    g_free(err);
    if (ok_out) {
        *ok_out = success;
    }
    return out ? out : g_strdup("");
}

static gboolean run_dispatch(const char *expression) {
    const char *argv[] = {HYPRCTL_BIN, "dispatch", expression, NULL};
    gboolean ok = FALSE;
    char *out = run_capture(argv, &ok);
    g_free(out);
    return ok;
}

static int as_int(const char *value, int fallback) {
    if (!value || !*value) {
        return fallback;
    }
    char *end = NULL;
    long parsed = strtol(value, &end, 10);
    if (end == value) {
        return fallback;
    }
    return (int)parsed;
}

static gint64 as_int64(const char *value, gint64 fallback) {
    if (!value || !*value) {
        return fallback;
    }
    char *end = NULL;
    long long parsed = strtoll(value, &end, 10);
    if (end == value) {
        return fallback;
    }
    return (gint64)parsed;
}

static int compare_ci(const char *a, const char *b) {
    char *fa = g_utf8_casefold(a ? a : "", -1);
    char *fb = g_utf8_casefold(b ? b : "", -1);
    int result = strcmp(fa, fb);
    g_free(fa);
    g_free(fb);
    return result;
}

static int compare_natural(const char *a, const char *b) {
    const char *pa = a ? a : "";
    const char *pb = b ? b : "";
    while (*pa || *pb) {
        gboolean da = g_ascii_isdigit(*pa);
        gboolean db = g_ascii_isdigit(*pb);
        if (da && db) {
            const char *sa = pa;
            const char *sb = pb;
            while (*pa == '0') {
                pa++;
            }
            while (*pb == '0') {
                pb++;
            }
            const char *na = pa;
            const char *nb = pb;
            while (g_ascii_isdigit(*pa)) {
                pa++;
            }
            while (g_ascii_isdigit(*pb)) {
                pb++;
            }
            gsize la = pa - na;
            gsize lb = pb - nb;
            if (la != lb) {
                return la < lb ? -1 : 1;
            }
            int cmp = strncmp(na, nb, la);
            if (cmp != 0) {
                return cmp < 0 ? -1 : 1;
            }
            (void)sa;
            (void)sb;
            continue;
        }
        if (da != db) {
            return da ? -1 : 1;
        }
        gunichar ca = g_utf8_get_char_validated(pa, -1);
        gunichar cb = g_utf8_get_char_validated(pb, -1);
        if (ca == (gunichar)-1 || ca == (gunichar)-2) {
            ca = (unsigned char)*pa;
        }
        if (cb == (gunichar)-1 || cb == (gunichar)-2) {
            cb = (unsigned char)*pb;
        }
        gunichar fa = g_unichar_tolower(ca);
        gunichar fb = g_unichar_tolower(cb);
        if (fa != fb) {
            return fa < fb ? -1 : 1;
        }
        if (!*pa || !*pb) {
            break;
        }
        pa = g_utf8_next_char(pa);
        pb = g_utf8_next_char(pb);
    }
    return 0;
}

/* -------------------------------------------------------------------------- */
/* Applications provider                                                       */
/* -------------------------------------------------------------------------- */

typedef struct {
    GDesktopAppInfo *info;
    char *action_id;
} AppAction;

static char *canonical_path(const char *path) {
    char *resolved = realpath(path, NULL);
    if (resolved) {
        return resolved;
    }
    return g_canonicalize_filename(path ? path : "", NULL);
}

static char *app_cache_path(void) {
    return g_build_filename(g_get_home_dir(), ".cache", "picker-applications", NULL);
}

static char *wofi_cache_path(void) {
    return g_build_filename(g_get_home_dir(), ".cache", "wofi-drun", NULL);
}

static GHashTable *read_launch_counts(void) {
    GHashTable *counts = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
    char *cache = app_cache_path();
    char *wofi = wofi_cache_path();
    char *path = g_file_test(cache, G_FILE_TEST_EXISTS) ? cache : wofi;
    gchar *content = NULL;
    if (g_file_get_contents(path, &content, NULL, NULL)) {
        gchar **lines = g_strsplit(content, "\n", -1);
        for (guint i = 0; lines[i]; i++) {
            char *line = lines[i];
            while (*line == ' ' || *line == '\t') {
                line++;
            }
            if (!*line) {
                continue;
            }
            char *end = NULL;
            long count = strtol(line, &end, 10);
            if (end == line) {
                continue;
            }
            while (*end == ' ' || *end == '\t') {
                end++;
            }
            char *entry = g_strdup(end);
            g_strstrip(entry);
            if (*entry) {
                g_hash_table_replace(counts, entry, GINT_TO_POINTER((int)count));
            } else {
                g_free(entry);
            }
        }
        g_strfreev(lines);
    }
    g_free(content);
    g_free(cache);
    g_free(wofi);
    return counts;
}

typedef struct {
    char *path;
    int count;
} CountEntry;

static int count_entry_cmp(const void *a, const void *b) {
    const CountEntry *ea = a;
    const CountEntry *eb = b;
    if (ea->count != eb->count) {
        return ea->count < eb->count ? 1 : -1;
    }
    return compare_ci(ea->path, eb->path);
}

static void write_launch_counts(GHashTable *counts) {
    char *cache = app_cache_path();
    char *dir = g_path_get_dirname(cache);
    g_mkdir_with_parents(dir, 0755);
    guint n = g_hash_table_size(counts);
    CountEntry *entries = g_new0(CountEntry, n + 1);
    GHashTableIter iter;
    gpointer key, value;
    guint i = 0;
    g_hash_table_iter_init(&iter, counts);
    while (g_hash_table_iter_next(&iter, &key, &value)) {
        entries[i].path = key;
        entries[i].count = GPOINTER_TO_INT(value);
        i++;
    }
    qsort(entries, n, sizeof(CountEntry), count_entry_cmp);
    GString *out = g_string_new(NULL);
    for (i = 0; i < n; i++) {
        g_string_append_printf(out, "%d %s\n", entries[i].count, entries[i].path);
    }
    g_file_set_contents(cache, out->str, out->len, NULL);
    g_string_free(out, TRUE);
    g_free(entries);
    g_free(dir);
    g_free(cache);
}

static void record_launch(GDesktopAppInfo *info) {
    const char *path = g_desktop_app_info_get_filename(info);
    if (!path || !*path) {
        return;
    }
    GHashTable *counts = read_launch_counts();
    int count = GPOINTER_TO_INT(g_hash_table_lookup(counts, path));
    g_hash_table_replace(counts, g_strdup(path), GINT_TO_POINTER(count + 1));
    write_launch_counts(counts);
    g_hash_table_unref(counts);
}

static void app_action_free(gpointer data) {
    AppAction *action = data;
    if (!action) {
        return;
    }
    if (action->info) {
        g_object_unref(action->info);
    }
    g_free(action->action_id);
    g_free(action);
}

static void app_default_cb(gpointer data) {
    AppAction *action = data;
    if (!action) {
        return;
    }
    record_launch(action->info);
    GError *error = NULL;
    if (!g_app_info_launch(G_APP_INFO(action->info), NULL, NULL, &error)) {
        const char *name = g_app_info_get_display_name(G_APP_INFO(action->info));
        fprintf(stderr, "picker: failed to launch %s\n", name ? name : "");
        g_clear_error(&error);
    }
}

static void app_action_cb(gpointer data) {
    AppAction *action = data;
    if (!action) {
        return;
    }
    record_launch(action->info);
    g_desktop_app_info_launch_action(action->info, action->action_id, NULL);
}

static char *replace_semicolons(const char *value) {
    if (!value) {
        return g_strdup("");
    }
    char *copy = g_strdup(value);
    for (char *p = copy; *p; p++) {
        if (*p == ';') {
            *p = ' ';
        }
    }
    g_strstrip(copy);
    return copy;
}

static GPtrArray *visible_applications(void) {
    GList *all = g_app_info_get_all();
    GHashTable *by_id = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
    char *data_dir = g_build_filename(g_get_user_data_dir(), "applications", NULL);
    char *local_apps = canonical_path(data_dir);
    g_free(data_dir);

    for (GList *l = all; l; l = l->next) {
        GAppInfo *info = l->data;
        if (!G_IS_DESKTOP_APP_INFO(info)) {
            continue;
        }
        GDesktopAppInfo *desktop = G_DESKTOP_APP_INFO(info);
        if (g_desktop_app_info_get_is_hidden(desktop) || !g_app_info_should_show(info)) {
            continue;
        }
        const char *app_id = g_app_info_get_id(info);
        if (!app_id || !*app_id) {
            continue;
        }
        GAppInfo *previous = g_hash_table_lookup(by_id, app_id);
        if (previous) {
            const char *prev_name = g_desktop_app_info_get_filename(G_DESKTOP_APP_INFO(previous));
            const char *cur_name = g_desktop_app_info_get_filename(desktop);
            char *prev_path = canonical_path(prev_name ? prev_name : "");
            char *cur_path = canonical_path(cur_name ? cur_name : "");
            char *prev_dir = g_path_get_dirname(prev_path);
            char *cur_dir = g_path_get_dirname(cur_path);
            gboolean prev_local = strcmp(prev_dir, local_apps) == 0;
            gboolean cur_local = strcmp(cur_dir, local_apps) == 0;
            g_free(prev_path);
            g_free(cur_path);
            g_free(prev_dir);
            g_free(cur_dir);
            if (prev_local && !cur_local) {
                continue;
            }
            if (!cur_local) {
                continue;
            }
        }
        g_hash_table_replace(by_id, g_strdup(app_id), info);
    }

    GPtrArray *infos = g_ptr_array_new_with_free_func(g_object_unref);
    GHashTableIter iter;
    gpointer key, value;
    g_hash_table_iter_init(&iter, by_id);
    while (g_hash_table_iter_next(&iter, &key, &value)) {
        g_ptr_array_add(infos, g_object_ref(value));
    }
    g_hash_table_unref(by_id);
    g_list_free_full(all, g_object_unref);
    g_free(local_apps);
    return infos;
}

static PickerItem *build_app_item(GDesktopAppInfo *info) {
    const char *display_name = g_app_info_get_display_name(G_APP_INFO(info));
    if (!display_name || !*display_name) {
        display_name = g_app_info_get_name(G_APP_INFO(info));
    }
    if (!display_name) {
        display_name = "";
    }
    const char *generic_name = g_desktop_app_info_get_generic_name(info);
    const char *description = g_app_info_get_description(G_APP_INFO(info));
    const char *commandline = g_app_info_get_commandline(G_APP_INFO(info));
    const gchar *const *keywords = g_desktop_app_info_get_keywords(info);
    const char *categories_raw = g_desktop_app_info_get_categories(info);
    char *categories = replace_semicolons(categories_raw);
    const char *app_id = g_app_info_get_id(G_APP_INFO(info));
    if (!app_id) {
        app_id = "";
    }

    GString *search = g_string_new(NULL);
    const char *basic[] = {display_name, generic_name, description, commandline,
                           keywords ? "" : "", categories, app_id, NULL};
    for (int i = 0; basic[i]; i++) {
        if (*basic[i]) {
            if (search->len) {
                g_string_append_c(search, ' ');
            }
            g_string_append(search, basic[i]);
        }
    }
    if (keywords) {
        for (guint i = 0; keywords[i]; i++) {
            if (search->len) {
                g_string_append_c(search, ' ');
            }
            g_string_append(search, keywords[i]);
        }
    }

    PickerItem *item = picker_item_new();
    picker_item_set_strings(item, *app_id ? app_id : display_name, display_name, "",
                            search->str);

    const gchar *const *action_ids = g_desktop_app_info_list_actions(info);
    if (action_ids) {
        for (guint i = 0; action_ids[i]; i++) {
            const char *action_id = action_ids[i];
            char *action_name = g_desktop_app_info_get_action_name(info, action_id);
            char *label = g_strdup(action_name ? action_name : action_id);
            GString *clean_label = g_string_new(NULL);
            for (const char *p = label; *p; p++) {
                if (*p != '_') {
                    g_string_append_c(clean_label, *p);
                }
            }
            g_free(label);
            if (clean_label->len == 0) {
                g_string_append(clean_label, action_id);
            }
            if (item->search_text && *item->search_text) {
                char *combined = g_strdup_printf("%s %s", item->search_text,
                                                 clean_label->str);
                g_free(item->search_text);
                item->search_text = combined;
            }
            AppAction *data = g_new0(AppAction, 1);
            data->info = g_object_ref(info);
            data->action_id = g_strdup(action_id);
            picker_item_add_action(item, clean_label->str, app_action_cb, data,
                                   app_action_free);
            g_string_free(clean_label, TRUE);
        }
    }

    AppAction *default_data = g_new0(AppAction, 1);
    default_data->info = g_object_ref(info);
    item->default_action = app_default_cb;
    item->default_data = default_data;
    item->default_destroy = app_action_free;
    g_string_free(search, TRUE);
    g_free(categories);
    return item;
}

typedef struct {
    PickerItem *item;
    int count;
} AppSortEntry;

static int app_sort_cmp(const void *a, const void *b) {
    const AppSortEntry *ea = a;
    const AppSortEntry *eb = b;
    if (ea->count != eb->count) {
        return ea->count < eb->count ? 1 : -1;
    }
    return compare_ci(ea->item->title, eb->item->title);
}

static GPtrArray *applications_load_items(const char *sort_key) {
    (void)sort_key;
    GPtrArray *items = g_ptr_array_new_with_free_func(picker_item_free);
    GHashTable *counts = read_launch_counts();
    GPtrArray *infos = visible_applications();
    AppSortEntry *entries = g_new0(AppSortEntry, infos->len + 1);
    for (guint i = 0; i < infos->len; i++) {
        GDesktopAppInfo *info = g_ptr_array_index(infos, i);
        PickerItem *item = build_app_item(info);
        const char *filename = g_desktop_app_info_get_filename(info);
        int count = filename ? GPOINTER_TO_INT(g_hash_table_lookup(counts, filename)) : 0;
        entries[i].item = item;
        entries[i].count = count;
    }
    qsort(entries, infos->len, sizeof(AppSortEntry), app_sort_cmp);
    for (guint i = 0; i < infos->len; i++) {
        g_ptr_array_add(items, entries[i].item);
    }
    g_free(entries);
    g_ptr_array_unref(infos);
    g_hash_table_unref(counts);
    return items;
}

/* -------------------------------------------------------------------------- */
/* Tmux sessions provider                                                      */
/* -------------------------------------------------------------------------- */

typedef struct {
    char *name;
    gint64 created;
    gint64 activity;
    gint64 last_attached;
    int attached;
    int windows;
} TmuxSession;

typedef struct {
    int window_index;
    char *window_name;
    gboolean window_active;
    int pane_index;
    gboolean pane_active;
    char *command;
    char *path;
    char *title;
    char *pi_file;
} TmuxPane;

typedef struct {
    char *session;
    int pid;
    char *tty;
} TmuxClient;

typedef struct {
    char *address;
    char *class_name;
    int pid;
    int workspace_id;
    int focus_history;
} HyprClient;

static void tmux_session_free(gpointer data) {
    TmuxSession *session = data;
    if (!session) {
        return;
    }
    g_free(session->name);
    g_free(session);
}

static void tmux_pane_free(gpointer data) {
    TmuxPane *pane = data;
    if (!pane) {
        return;
    }
    g_free(pane->window_name);
    g_free(pane->command);
    g_free(pane->path);
    g_free(pane->title);
    g_free(pane->pi_file);
    g_free(pane);
}

static void tmux_client_free(gpointer data) {
    TmuxClient *client = data;
    if (!client) {
        return;
    }
    g_free(client->session);
    g_free(client->tty);
    g_free(client);
}

static void hypr_client_free(gpointer data) {
    HyprClient *client = data;
    if (!client) {
        return;
    }
    g_free(client->address);
    g_free(client->class_name);
    g_free(client);
}

static GPtrArray *list_tmux_sessions(void) {
    GPtrArray *sessions = g_ptr_array_new_with_free_func(tmux_session_free);
    const char *fmt =
        "#{session_name}\t#{session_created}\t#{session_activity}\t"
        "#{session_last_attached}\t#{session_attached}\t#{session_windows}";
    const char *argv[] = {TMUX_BIN, "list-sessions", "-F", fmt, NULL};
    gboolean ok = FALSE;
    char *out = run_capture(argv, &ok);
    if (!ok) {
        g_free(out);
        return sessions;
    }
    gchar **lines = g_strsplit(out, "\n", -1);
    for (guint i = 0; lines[i]; i++) {
        if (!*lines[i]) {
            continue;
        }
        gchar **fields = g_strsplit(lines[i], "\t", -1);
        guint n = g_strv_length(fields);
        if (n >= 6) {
            TmuxSession *session = g_new0(TmuxSession, 1);
            session->name = g_strdup(fields[0]);
            session->created = as_int64(fields[1], 0);
            session->activity = as_int64(fields[2], 0);
            session->last_attached = as_int64(fields[3], 0);
            session->attached = as_int(fields[4], 0);
            session->windows = as_int(fields[5], 0);
            g_ptr_array_add(sessions, session);
        }
        g_strfreev(fields);
    }
    g_strfreev(lines);
    g_free(out);
    return sessions;
}

static void panes_array_free(gpointer data) {
    g_ptr_array_unref(data);
}

static GHashTable *list_tmux_panes(void) {
    GHashTable *panes = g_hash_table_new_full(g_str_hash, g_str_equal, g_free,
                                              panes_array_free);
    const char *fmt =
        "#{session_name}\t#{window_index}\t#{window_name}\t#{window_active}\t"
        "#{pane_index}\t#{pane_active}\t#{pane_current_command}\t"
        "#{pane_current_path}\t#{pane_title}\t#{@pi_session_file}";
    const char *argv[] = {TMUX_BIN, "list-panes", "-a", "-F", fmt, NULL};
    gboolean ok = FALSE;
    char *out = run_capture(argv, &ok);
    if (!ok) {
        g_free(out);
        return panes;
    }
    gchar **lines = g_strsplit(out, "\n", -1);
    for (guint i = 0; lines[i]; i++) {
        if (!*lines[i]) {
            continue;
        }
        gchar **fields = g_strsplit(lines[i], "\t", -1);
        guint n = g_strv_length(fields);
        if (n < 1) {
            g_strfreev(fields);
            continue;
        }
        const char *empty = "";
        const char *session_name = fields[0];
        const char *window_index = n > 1 ? fields[1] : empty;
        const char *window_name = n > 2 ? fields[2] : empty;
        const char *window_active = n > 3 ? fields[3] : empty;
        const char *pane_index = n > 4 ? fields[4] : empty;
        const char *pane_active = n > 5 ? fields[5] : empty;
        const char *command = n > 6 ? fields[6] : empty;
        const char *path = n > 7 ? fields[7] : empty;
        const char *title = n > 8 ? fields[8] : empty;
        const char *pi_file = n > 9 ? fields[9] : empty;
        GPtrArray *session_panes = g_hash_table_lookup(panes, session_name);
        if (!session_panes) {
            session_panes = g_ptr_array_new_with_free_func(tmux_pane_free);
            g_hash_table_insert(panes, g_strdup(session_name), session_panes);
        }
        TmuxPane *pane = g_new0(TmuxPane, 1);
        pane->window_index = as_int(window_index, 0);
        pane->window_name = g_strdup(window_name);
        pane->window_active = strcmp(window_active, "1") == 0;
        pane->pane_index = as_int(pane_index, 0);
        pane->pane_active = strcmp(pane_active, "1") == 0;
        pane->command = g_strdup(command);
        pane->path = g_strdup(path);
        pane->title = g_strdup(title);
        pane->pi_file = g_strdup(pi_file);
        g_ptr_array_add(session_panes, pane);
        g_strfreev(fields);
    }
    g_strfreev(lines);
    g_free(out);
    return panes;
}

static char *json_node_string(JsonNode *node) {
    if (!node || !JSON_NODE_HOLDS_VALUE(node)) {
        return NULL;
    }
    GType type = json_node_get_value_type(node);
    if (type == G_TYPE_STRING) {
        return g_strdup(json_node_get_string(node));
    }
    return NULL;
}

static char *json_member_string(JsonObject *obj, const char *name) {
    if (!obj || !json_object_has_member(obj, name)) {
        return NULL;
    }
    return json_node_string(json_object_get_member(obj, name));
}

static gint64 json_member_int(JsonObject *obj, const char *name, gint64 fallback) {
    if (!obj || !json_object_has_member(obj, name)) {
        return fallback;
    }
    JsonNode *node = json_object_get_member(obj, name);
    if (!node || !JSON_NODE_HOLDS_VALUE(node)) {
        return fallback;
    }
    GType type = json_node_get_value_type(node);
    if (type == G_TYPE_INT64 || type == G_TYPE_INT || type == G_TYPE_LONG ||
        type == G_TYPE_UINT64) {
        return json_node_get_int(node);
    }
    if (type == G_TYPE_STRING) {
        return as_int64(json_node_get_string(node), fallback);
    }
    return fallback;
}

static char *parse_message_record(const char *raw, char **role_out) {
    *role_out = NULL;
    JsonParser *parser = json_parser_new();
    if (!json_parser_load_from_data(parser, raw, -1, NULL)) {
        g_object_unref(parser);
        return NULL;
    }
    JsonNode *root = json_parser_get_root(parser);
    if (!root || !JSON_NODE_HOLDS_OBJECT(root)) {
        g_object_unref(parser);
        return NULL;
    }
    JsonObject *obj = json_node_get_object(root);
    char *type = json_member_string(obj, "type");
    if (!type || strcmp(type, "message") != 0) {
        g_free(type);
        g_object_unref(parser);
        return NULL;
    }
    g_free(type);
    if (!json_object_has_member(obj, "message")) {
        g_object_unref(parser);
        return NULL;
    }
    JsonNode *msg_node = json_object_get_member(obj, "message");
    if (!msg_node || !JSON_NODE_HOLDS_OBJECT(msg_node)) {
        g_object_unref(parser);
        return NULL;
    }
    JsonObject *msg = json_node_get_object(msg_node);
    char *role = json_member_string(msg, "role");
    if (!role || (strcmp(role, "assistant") != 0 && strcmp(role, "user") != 0)) {
        g_free(role);
        g_object_unref(parser);
        return NULL;
    }

    GString *joined = g_string_new(NULL);
    if (json_object_has_member(msg, "content")) {
        JsonNode *content = json_object_get_member(msg, "content");
        if (content && JSON_NODE_HOLDS_VALUE(content) &&
            json_node_get_value_type(content) == G_TYPE_STRING) {
            g_string_append(joined, json_node_get_string(content));
        } else if (content && JSON_NODE_HOLDS_ARRAY(content)) {
            JsonArray *array = json_node_get_array(content);
            guint len = json_array_get_length(array);
            for (guint i = 0; i < len; i++) {
                JsonNode *element = json_array_get_element(array, i);
                if (!element || !JSON_NODE_HOLDS_OBJECT(element)) {
                    continue;
                }
                char *text = json_member_string(json_node_get_object(element), "text");
                if (!text) {
                    continue;
                }
                if (joined->len) {
                    g_string_append_c(joined, ' ');
                }
                g_string_append(joined, text);
                g_free(text);
            }
        }
    }

    if (joined->len == 0) {
        g_string_free(joined, TRUE);
        g_free(role);
        g_object_unref(parser);
        return NULL;
    }

    init_regexes();
    char *no_image = g_regex_replace_literal(image_re, joined->str, -1, 0, " ", 0, NULL);
    g_string_free(joined, TRUE);
    if (!no_image) {
        g_free(role);
        g_object_unref(parser);
        return NULL;
    }
    char *first = clean_text(no_image, 800, FALSE);
    g_free(no_image);
    if (!*first) {
        g_free(first);
        g_free(role);
        g_object_unref(parser);
        return NULL;
    }
    char *second = clean_text(first, 800, TRUE);
    g_free(first);
    if (!*second) {
        g_free(second);
        g_free(role);
        g_object_unref(parser);
        return NULL;
    }
    *role_out = role;
    g_object_unref(parser);
    return second;
}

static char *last_session_summary(const char *path) {
    if (!path || !*path) {
        return g_strdup("");
    }
    char *expanded = NULL;
    if (path[0] == '~' && (path[1] == '/' || path[1] == '\0')) {
        expanded = g_build_filename(g_get_home_dir(), path + 1, NULL);
    } else {
        expanded = g_strdup(path);
    }
    struct stat st;
    if (stat(expanded, &st) != 0 || !S_ISREG(st.st_mode)) {
        g_free(expanded);
        return g_strdup("");
    }
    FILE *stream = fopen(expanded, "rb");
    g_free(expanded);
    if (!stream) {
        return g_strdup("");
    }
    gint64 size = st.st_size;
    const gsize chunk_size = 256 * 1024;
    const gsize max_read = 32 * 1024 * 1024;
    gint64 position = size;
    gsize read_total = 0;
    GString *carry = g_string_new(NULL);
    char *buffer = g_malloc(chunk_size + 1);
    char *last_user = NULL;

    while (position > 0 && read_total < max_read) {
        gsize read_size = chunk_size;
        if ((gint64)read_size > position) {
            read_size = position;
        }
        if (read_total + read_size > max_read) {
            read_size = max_read - read_total;
        }
        position -= read_size;
        if (fseeko(stream, position, SEEK_SET) != 0) {
            break;
        }
        size_t got = fread(buffer, 1, read_size, stream);
        if (got == 0) {
            break;
        }
        read_total += got;
        GString *data = g_string_new_len(buffer, got);
        g_string_append_len(data, carry->str, carry->len);
        g_string_truncate(carry, 0);
        gchar **lines = g_strsplit(data->str, "\n", -1);
        gint n = g_strv_length(lines);
        gint start = 0;
        if (position > 0) {
            g_string_assign(carry, lines[0]);
            start = 1;
        }
        for (gint i = n - 1; i >= start; i--) {
            if (!lines[i] || !*lines[i]) {
                continue;
            }
            gboolean all_space = TRUE;
            for (const char *p = lines[i]; *p; p++) {
                if (!g_ascii_isspace(*p)) {
                    all_space = FALSE;
                    break;
                }
            }
            if (all_space) {
                continue;
            }
            char *role = NULL;
            char *text = parse_message_record(lines[i], &role);
            if (text) {
                if (role && strcmp(role, "assistant") == 0) {
                    g_free(role);
                    g_free(last_user);
                    g_strfreev(lines);
                    g_string_free(data, TRUE);
                    g_string_free(carry, TRUE);
                    g_free(buffer);
                    fclose(stream);
                    return text;
                }
                if (role && strcmp(role, "user") == 0 && !last_user) {
                    last_user = g_strdup(text);
                }
                g_free(text);
            }
            g_free(role);
        }
        g_strfreev(lines);
        g_string_free(data, TRUE);
    }
    fclose(stream);
    g_string_free(carry, TRUE);
    g_free(buffer);
    return last_user ? last_user : g_strdup("");
}

static gboolean is_border_line(const char *line) {
    if (!line || !*line) {
        return FALSE;
    }
    int count = 0;
    for (const char *p = line; *p; p = g_utf8_next_char(p)) {
        gunichar c = g_utf8_get_char(p);
        if (c == ' ' || c == '-' || c == '_' || c == '=' || c == '~') {
            count++;
            continue;
        }
        if (c == 0x2500 || c == 0x2501 || c == 0x2550 || c == 0x2502 ||
            c == 0x2503 || c == 0x2551 || c == 0x2550) {
            count++;
            continue;
        }
        return FALSE;
    }
    return count >= 3;
}

static char *capture_pane_preview(const char *session_name) {
    char *target = g_strdup_printf("=%s:", session_name ? session_name : "");
    const char *argv[] = {TMUX_BIN, "capture-pane", "-p", "-t", target, "-S", "-20",
                          NULL};
    gboolean ok = FALSE;
    char *out = run_capture(argv, &ok);
    g_free(target);
    if (!ok || !out) {
        g_free(out);
        return g_strdup("");
    }
    gchar **lines = g_strsplit(out, "\n", -1);
    GPtrArray *collected = g_ptr_array_new_with_free_func(g_free);
    for (gint i = (gint)g_strv_length(lines) - 1; i >= 0; i--) {
        char *line = clean_text(lines[i], -1, FALSE);
        if (!*line) {
            g_free(line);
            continue;
        }
        if (strcmp(line, "$") == 0 || strcmp(line, "%") == 0 ||
            strcmp(line, ">") == 0 || strcmp(line, "#") == 0 ||
            strcmp(line, "❯") == 0 || strcmp(line, "λ") == 0 ||
            strcmp(line, "~") == 0 || is_border_line(line) ||
            g_regex_match(prompt_timestamp_re, line, 0, NULL) ||
            strstr(line, "DeepSeek:") != NULL) {
            g_free(line);
            continue;
        }
        char *limited = clean_text(line, 200, FALSE);
        g_free(line);
        g_ptr_array_add(collected, limited);
        if (collected->len >= 4) {
            break;
        }
    }
    GString *result = g_string_new(NULL);
    for (gint i = (gint)collected->len - 1; i >= 0; i--) {
        if (result->len) {
            g_string_append_c(result, '\n');
        }
        g_string_append(result, g_ptr_array_index(collected, i));
    }
    g_ptr_array_unref(collected);
    g_strfreev(lines);
    g_free(out);
    return g_string_free(result, FALSE);
}

static char *tmux_preview_loader(gpointer data) {
    return capture_pane_preview((const char *)data);
}

static char *compact_path(const char *path, int limit) {
    if (!path) {
        return g_strdup("");
    }
    char *value = g_strdup(path);
    const char *home = g_get_home_dir();
    if (home && strcmp(value, home) == 0) {
        g_free(value);
        value = g_strdup("~");
    } else if (home && g_str_has_prefix(value, home) &&
               value[strlen(home)] == '/') {
        char *rest = g_strdup(value + strlen(home));
        g_free(value);
        value = g_strdup_printf("~%s", rest);
        g_free(rest);
    }
    if (g_utf8_strlen(value, -1) > limit) {
        gchar **parts = g_strsplit(value, "/", -1);
        guint n = g_strv_length(parts);
        if (n >= 2) {
            char *shortened = g_strdup_printf("…/%s/%s", parts[n - 2], parts[n - 1]);
            g_free(value);
            value = shortened;
        } else if (n == 1) {
            char *shortened = g_strdup_printf("…/%s", parts[0]);
            g_free(value);
            value = shortened;
        }
        g_strfreev(parts);
        if (g_utf8_strlen(value, -1) > limit) {
            char *limited = clean_text(value, limit, FALSE);
            g_free(value);
            value = limited;
        }
    }
    return value;
}

static char *meaningful_title(const char *title) {
    char *cleaned = clean_text(title, -1, FALSE);
    if (!*cleaned) {
        g_free(cleaned);
        return g_strdup("");
    }
    char *folded = g_utf8_casefold(cleaned, -1);
    static const char *generic[] = {"", "arch", "window", "zsh", "bash",
                                    "sh", "fish", "tmux", NULL};
    gboolean is_generic = FALSE;
    for (int i = 0; generic[i]; i++) {
        if (strcmp(folded, generic[i]) == 0) {
            is_generic = TRUE;
            break;
        }
    }
    gboolean is_prefix = g_str_has_prefix(folded, "pi-bolt -") ||
                         g_str_has_prefix(folded, "root@");
    g_free(folded);
    if (is_generic || is_prefix) {
        g_free(cleaned);
        return g_strdup("");
    }
    return cleaned;
}

static char *display_date(gint64 timestamp, time_t now) {
    if (timestamp <= 0) {
        return g_strdup("unknown");
    }
    time_t value = (time_t)timestamp;
    struct tm tm_value;
    struct tm tm_now;
    localtime_r(&value, &tm_value);
    localtime_r(&now, &tm_now);
    char buffer[64];
    if (tm_value.tm_year == tm_now.tm_year) {
        strftime(buffer, sizeof(buffer), "%m-%d %H:%M", &tm_value);
    } else {
        strftime(buffer, sizeof(buffer), "%Y-%m-%d %H:%M", &tm_value);
    }
    return g_strdup(buffer);
}

typedef struct {
    int index;
    char *name;
    gboolean active;
    GPtrArray *panes;
} WindowGroup;

static int window_group_cmp(const void *a, const void *b) {
    const WindowGroup *ga = a;
    const WindowGroup *gb = b;
    if (ga->index == gb->index) {
        return 0;
    }
    return ga->index < gb->index ? -1 : 1;
}

static char *build_window_lines(GPtrArray *panes) {
    GArray *groups = g_array_new(FALSE, FALSE, sizeof(WindowGroup));
    for (guint i = 0; i < panes->len; i++) {
        TmuxPane *pane = g_ptr_array_index(panes, i);
        WindowGroup *group = NULL;
        for (guint j = 0; j < groups->len; j++) {
            WindowGroup *candidate = &g_array_index(groups, WindowGroup, j);
            if (candidate->index == pane->window_index) {
                group = candidate;
                break;
            }
        }
        if (!group) {
            WindowGroup created = {0};
            created.index = pane->window_index;
            created.name = g_strdup(pane->window_name ? pane->window_name : "");
            created.panes = g_ptr_array_new();
            g_array_append_val(groups, created);
            group = &g_array_index(groups, WindowGroup, groups->len - 1);
        }
        if (pane->window_active) {
            group->active = TRUE;
        }
        g_ptr_array_add(group->panes, pane);
    }
    if (groups->len > 1) {
        qsort(groups->data, groups->len, sizeof(WindowGroup), window_group_cmp);
    }
    GString *out = g_string_new(NULL);
    for (guint i = 0; i < groups->len; i++) {
        WindowGroup *group = &g_array_index(groups, WindowGroup, i);
        TmuxPane *main_pane = NULL;
        for (guint j = 0; j < group->panes->len; j++) {
            TmuxPane *pane = g_ptr_array_index(group->panes, j);
            if (pane->pane_active) {
                main_pane = pane;
                break;
            }
        }
        if (!main_pane && group->panes->len) {
            main_pane = g_ptr_array_index(group->panes, 0);
        }
        char *command = clean_text(main_pane ? main_pane->command : "", -1, FALSE);
        if (!*command) {
            g_free(command);
            command = g_strdup("shell");
        }
        char *path = compact_path(main_pane ? main_pane->path : "", 28);
        GString *line = g_string_new(NULL);
        g_string_append_printf(line, "%d  %s", group->index, command);
        if (*path) {
            g_string_append_printf(line, " %s", path);
        }
        char *name = clean_text(group->name, -1, FALSE);
        char *folded_name = g_utf8_casefold(name, -1);
        char *folded_command = g_utf8_casefold(command, -1);
        char *folded_path = g_utf8_casefold(path, -1);
        if (*name && strcmp(folded_name, folded_command) != 0 &&
            strcmp(folded_name, folded_path) != 0 &&
            strcmp(folded_name, "window") != 0 &&
            strcmp(folded_name, "tmux") != 0) {
            g_string_append_printf(line, "  [%s]", name);
        }
        GString *notes = g_string_new(NULL);
        if (group->active) {
            g_string_append(notes, "active");
        }
        if (group->panes->len > 1) {
            if (notes->len) {
                g_string_append(notes, ", ");
            }
            g_string_append_printf(notes, "%u panes", group->panes->len);
        }
        if (notes->len) {
            g_string_append_printf(line, "  (%s)", notes->str);
        }
        g_string_free(notes, TRUE);
        g_free(folded_name);
        g_free(folded_command);
        g_free(folded_path);
        g_free(name);
        g_free(command);
        g_free(path);
        if (out->len) {
            g_string_append_c(out, '\n');
        }
        g_string_append(out, line->str);
        g_string_free(line, TRUE);
    }
    for (guint i = 0; i < groups->len; i++) {
        WindowGroup *group = &g_array_index(groups, WindowGroup, i);
        g_free(group->name);
        g_ptr_array_free(group->panes, TRUE);
    }
    g_array_free(groups, TRUE);
    return g_string_free(out, FALSE);
}

typedef struct {
    PickerItem *item;
    gint64 timestamp;
    gint64 created;
} TmuxEntry;

static int tmux_sort_mode;
static int tmux_entry_cmp(const void *a, const void *b) {
    const TmuxEntry *ea = a;
    const TmuxEntry *eb = b;
    if (tmux_sort_mode == 2) {
        return compare_natural(ea->item->title, eb->item->title);
    }
    if (tmux_sort_mode == 1) {
        if (ea->created != eb->created) {
            return ea->created < eb->created ? 1 : -1;
        }
    } else {
        if (ea->timestamp != eb->timestamp) {
            return ea->timestamp < eb->timestamp ? 1 : -1;
        }
    }
    return compare_natural(ea->item->title, eb->item->title);
}

static gboolean pane_is_pi(TmuxPane *pane) {
    if (!pane || !pane->command) {
        return FALSE;
    }
    char *command = clean_text(pane->command, -1, FALSE);
    gboolean result = strcmp(command, "pi") == 0 || strcmp(command, "pi-bolt") == 0;
    g_free(command);
    return result;
}

static PickerItem *build_tmux_item(TmuxSession *session, GPtrArray *panes,
                                   const char *sort_key, time_t now,
                                   GHashTable *prompt_cache) {
    TmuxPane *active_pane = NULL;
    for (guint i = 0; i < panes->len; i++) {
        TmuxPane *pane = g_ptr_array_index(panes, i);
        if (pane->window_active && pane->pane_active) {
            active_pane = pane;
            break;
        }
    }
    if (!active_pane) {
        for (guint i = 0; i < panes->len; i++) {
            TmuxPane *pane = g_ptr_array_index(panes, i);
            if (pane->pane_active) {
                active_pane = pane;
                break;
            }
        }
    }
    if (!active_pane && panes->len) {
        active_pane = g_ptr_array_index(panes, 0);
    }

    char *command = clean_text(active_pane ? active_pane->command : "", -1, FALSE);
    if (!*command) {
        g_free(command);
        command = g_strdup("shell");
    }
    char *path = compact_path(active_pane ? active_pane->path : "", 28);
    char *context = g_strstrip(g_strdup_printf("%s %s", command, path));

    char *pi_summary = NULL;
    if (active_pane && (strcmp(command, "pi") == 0 || strcmp(command, "pi-bolt") == 0)) {
        GPtrArray *candidates = g_ptr_array_new();
        g_ptr_array_add(candidates, active_pane);
        for (guint i = 0; i < panes->len; i++) {
            TmuxPane *pane = g_ptr_array_index(panes, i);
            if (pane != active_pane && pane_is_pi(pane)) {
                g_ptr_array_add(candidates, pane);
            }
        }
        for (guint i = 0; i < candidates->len; i++) {
            TmuxPane *pane = g_ptr_array_index(candidates, i);
            if (!pane->pi_file || !*pane->pi_file) {
                continue;
            }
            char *summary = g_hash_table_lookup(prompt_cache, pane->pi_file);
            if (!summary) {
                summary = last_session_summary(pane->pi_file);
                g_hash_table_insert(prompt_cache, g_strdup(pane->pi_file), summary);
            }
            if (summary && *summary) {
                pi_summary = g_strdup(summary);
                break;
            }
        }
        g_ptr_array_free(candidates, TRUE);
    }

    char *title = meaningful_title(active_pane ? active_pane->title : "");
    gboolean wants_preview = !pi_summary && !*title && strcmp(command, "pi") != 0 &&
                             strcmp(command, "pi-bolt") != 0;

    int windows_count = session->windows;
    if (windows_count <= 0) {
        GHashTable *indices = g_hash_table_new(g_direct_hash, g_direct_equal);
        for (guint i = 0; i < panes->len; i++) {
            TmuxPane *pane = g_ptr_array_index(panes, i);
            g_hash_table_add(indices, GINT_TO_POINTER(pane->window_index));
        }
        windows_count = g_hash_table_size(indices);
        g_hash_table_unref(indices);
    }
    char *window_lines = build_window_lines(panes);
    gint64 recent_ts = session->created;
    if (session->activity > recent_ts) {
        recent_ts = session->activity;
    }
    if (session->last_attached > recent_ts) {
        recent_ts = session->last_attached;
    }
    gint64 timestamp = (sort_key && strcmp(sort_key, "created") == 0)
                           ? session->created
                           : recent_ts;
    char *date_text = display_date(timestamp, now);
    gboolean attached = session->attached > 0;
    const char *status = attached ? "attached" : "detached";
    char *meta = g_strdup_printf("%s\t%dw\t%s\t%s", date_text,
                                 windows_count, status, context);

    PickerItem *item = picker_item_new();
    picker_item_set_strings(item, session->name, session->name, meta, "");
    if (pi_summary) {
        picker_item_add_detail(item, "Summary", pi_summary);
    } else if (title && *title) {
        picker_item_add_detail(item, "Summary", title);
    }
    if (wants_preview) {
        picker_item_add_lazy_detail(item, "Last output", tmux_preview_loader,
                                    g_strdup(session->name), g_free);
    }
    if (*window_lines) {
        picker_item_add_detail(item, "Windows", window_lines);
    }
    char *created_text = display_date(session->created, now);
    char *activity_text = display_date(session->activity, now);
    char *attached_text = session->last_attached
                              ? display_date(session->last_attached, now)
                              : g_strdup("never");
    char *timing = g_strdup_printf("Created %s  ·  Last active %s  ·  Last attached %s",
                                   created_text, activity_text, attached_text);
    picker_item_add_detail(item, "Timing", timing);

    GString *search = g_string_new(NULL);
    g_string_append_printf(search, "%s\n%s\n%s", session->name, meta, context);
    for (guint i = 0; i < item->details->len; i++) {
        PickerDetail *detail = g_ptr_array_index(item->details, i);
        g_string_append_printf(search, "\n%s %s", detail->label,
                               detail->text ? detail->text : "");
    }
    for (guint i = 0; i < panes->len; i++) {
        TmuxPane *pane = g_ptr_array_index(panes, i);
        g_string_append_printf(search, "\n%s\n%s\n%s\n%s",
                               pane->window_name ? pane->window_name : "",
                               pane->command ? pane->command : "",
                               pane->path ? pane->path : "",
                               pane->title ? pane->title : "");
    }
    g_free(item->search_text);
    item->search_text = g_string_free(search, FALSE);
    item->default_action = NULL;

    /* The callback is installed below so the session name can be owned by the item. */
    (void)created_text;
    (void)activity_text;
    (void)attached_text;
    (void)timing;
    (void)window_lines;
    (void)date_text;
    (void)meta;
    g_free(created_text);
    g_free(activity_text);
    g_free(attached_text);
    g_free(timing);
    g_free(window_lines);
    g_free(date_text);
    g_free(meta);
    g_free(context);
    g_free(path);
    g_free(command);
    g_free(title);
    g_free(pi_summary);
    return item;
}

static void tmux_activate_session_cb(gpointer data) {
    const char *session_name = data;
    if (!session_name || !*session_name) {
        return;
    }
    char *target = g_strdup_printf("=%s", session_name);
    const char *has_argv[] = {TMUX_BIN, "has-session", "-t", target, NULL};
    gboolean exists = FALSE;
    char *ignored = run_capture(has_argv, &exists);
    g_free(ignored);
    if (!exists) {
        char *message = g_strdup_printf("Session %s no longer exists.", session_name);
        const char *notify_argv[] = {NOTIFY_BIN, "-a", "Tmux sessions",
                                     "Tmux sessions", message, NULL};
        gboolean ok = FALSE;
        char *notify_out = run_capture(notify_argv, &ok);
        g_free(notify_out);
        g_free(message);
        g_free(target);
        return;
    }

    /* list-hypr-clients */
    GPtrArray *hypr_clients = g_ptr_array_new_with_free_func(hypr_client_free);
    {
        const char *argv[] = {HYPRCTL_BIN, "clients", "-j", NULL};
        gboolean ok = FALSE;
        char *out = run_capture(argv, &ok);
        if (ok && out && *out) {
            JsonParser *parser = json_parser_new();
            if (json_parser_load_from_data(parser, out, -1, NULL)) {
                JsonNode *root = json_parser_get_root(parser);
                if (root && JSON_NODE_HOLDS_ARRAY(root)) {
                    JsonArray *array = json_node_get_array(root);
                    guint len = json_array_get_length(array);
                    for (guint i = 0; i < len; i++) {
                        JsonNode *element = json_array_get_element(array, i);
                        if (!element || !JSON_NODE_HOLDS_OBJECT(element)) {
                            continue;
                        }
                        JsonObject *obj = json_node_get_object(element);
                        char *address = json_member_string(obj, "address");
                        char *class_name = json_member_string(obj, "class");
                        if (!address || !class_name) {
                            g_free(address);
                            g_free(class_name);
                            continue;
                        }
                        HyprClient *client = g_new0(HyprClient, 1);
                        client->address = address;
                        client->class_name = class_name;
                        client->pid = (int)json_member_int(obj, "pid", 0);
                        client->focus_history = (int)json_member_int(obj, "focusHistoryID", 9999);
                        if (json_object_has_member(obj, "workspace")) {
                            JsonNode *ws_node = json_object_get_member(obj, "workspace");
                            if (ws_node && JSON_NODE_HOLDS_OBJECT(ws_node)) {
                                client->workspace_id =
                                    (int)json_member_int(json_node_get_object(ws_node), "id", 0);
                            }
                        }
                        g_ptr_array_add(hypr_clients, client);
                    }
                }
            }
            g_object_unref(parser);
        }
        g_free(out);
    }

    int active_workspace_id = 0;
    char *active_workspace_name = NULL;
    {
        const char *argv[] = {HYPRCTL_BIN, "activeworkspace", "-j", NULL};
        gboolean ok = FALSE;
        char *out = run_capture(argv, &ok);
        if (ok && out && *out) {
            JsonParser *parser = json_parser_new();
            if (json_parser_load_from_data(parser, out, -1, NULL)) {
                JsonNode *root = json_parser_get_root(parser);
                if (root && JSON_NODE_HOLDS_OBJECT(root)) {
                    JsonObject *obj = json_node_get_object(root);
                    active_workspace_id = (int)json_member_int(obj, "id", 0);
                    active_workspace_name = json_member_string(obj, "name");
                }
            }
            g_object_unref(parser);
        }
        g_free(out);
    }
    if (!active_workspace_name || !*active_workspace_name) {
        g_free(active_workspace_name);
        active_workspace_name = g_strdup_printf("%d", active_workspace_id ? active_workspace_id : 1);
    }

    /* list tmux clients */
    GPtrArray *tmux_clients = g_ptr_array_new_with_free_func(tmux_client_free);
    {
        const char *fmt = "#{client_session}\t#{client_pid}\t#{client_tty}";
        const char *argv[] = {TMUX_BIN, "list-clients", "-F", fmt, NULL};
        gboolean ok = FALSE;
        char *out = run_capture(argv, &ok);
        if (ok && out) {
            gchar **lines = g_strsplit(out, "\n", -1);
            for (guint i = 0; lines[i]; i++) {
                if (!*lines[i]) {
                    continue;
                }
                gchar **fields = g_strsplit(lines[i], "\t", -1);
                guint n = g_strv_length(fields);
                if (n >= 2) {
                    TmuxClient *client = g_new0(TmuxClient, 1);
                    client->session = g_strdup(fields[0]);
                    client->pid = as_int(fields[1], 0);
                    client->tty = g_strdup(n > 2 ? fields[2] : "");
                    g_ptr_array_add(tmux_clients, client);
                }
                g_strfreev(fields);
            }
            g_strfreev(lines);
        }
        g_free(out);
    }

    HyprClient *best = NULL;
    for (guint i = 0; i < tmux_clients->len; i++) {
        TmuxClient *client = g_ptr_array_index(tmux_clients, i);
        if (!client->session || strcmp(client->session, session_name) != 0) {
            continue;
        }
        int pid = client->pid;
        int seen[64];
        int seen_count = 0;
        while (pid > 1 && seen_count < 64) {
            gboolean already = FALSE;
            for (int j = 0; j < seen_count; j++) {
                if (seen[j] == pid) {
                    already = TRUE;
                    break;
                }
            }
            if (already) {
                break;
            }
            seen[seen_count++] = pid;
            gboolean matched = FALSE;
            for (guint h = 0; h < hypr_clients->len; h++) {
                HyprClient *hc = g_ptr_array_index(hypr_clients, h);
                char *folded = g_utf8_casefold(hc->class_name ? hc->class_name : "", -1);
                gboolean ghostty = strstr(folded, "ghostty") != NULL;
                g_free(folded);
                if (hc->pid == pid && ghostty && hc->address && *hc->address) {
                    if (!best) {
                        best = hc;
                    } else {
                        int best_active =
                            (active_workspace_id != 0 &&
                             best->workspace_id == active_workspace_id)
                                ? 0
                                : 1;
                        int cand_active =
                            (active_workspace_id != 0 &&
                             hc->workspace_id == active_workspace_id)
                                ? 0
                                : 1;
                        if (cand_active < best_active ||
                            (cand_active == best_active &&
                             hc->focus_history < best->focus_history)) {
                            best = hc;
                        }
                    }
                    matched = TRUE;
                    break;
                }
            }
            if (matched) {
                break;
            }
            char *status_path = g_strdup_printf("/proc/%d/status", pid);
            char *contents = NULL;
            int parent = 0;
            if (g_file_get_contents(status_path, &contents, NULL, NULL)) {
                gchar **lines = g_strsplit(contents, "\n", -1);
                for (guint l = 0; lines[l]; l++) {
                    if (g_str_has_prefix(lines[l], "PPid:")) {
                        parent = as_int(lines[l] + 5, 0);
                        break;
                    }
                }
                g_strfreev(lines);
            }
            g_free(contents);
            g_free(status_path);
            if (parent <= 1) {
                break;
            }
            pid = parent;
        }
    }

    if (best) {
        /* Lua string literals need escaped quotes/backslashes. */
        GString *escaped_workspace = g_string_new("\"");
        for (const char *p = active_workspace_name; *p; p++) {
            if (*p == '\\' || *p == '"') {
                g_string_append_c(escaped_workspace, '\\');
            }
            g_string_append_c(escaped_workspace, *p);
        }
        g_string_append_c(escaped_workspace, '"');
        GString *escaped_selector = g_string_new("\"address:");
        for (const char *p = best->address; *p; p++) {
            if (*p == '\\' || *p == '"') {
                g_string_append_c(escaped_selector, '\\');
            }
            g_string_append_c(escaped_selector, *p);
        }
        g_string_append_c(escaped_selector, '"');
        char *move_expr = g_strdup_printf(
            "hl.dsp.window.move({ workspace = %s, follow = false, window = %s })",
            escaped_workspace->str, escaped_selector->str);
        char *focus_expr = g_strdup_printf(
            "hl.dsp.focus({ window = %s })", escaped_selector->str);
        run_dispatch(move_expr);
        run_dispatch(focus_expr);
        g_free(move_expr);
        g_free(focus_expr);
        g_string_free(escaped_workspace, TRUE);
        g_string_free(escaped_selector, TRUE);
    } else {
        char **envp = g_get_environ();
        envp = g_environ_unsetenv(envp, "TMUX");
        envp = g_environ_unsetenv(envp, "TMUX_PANE");
        char *attach_target = g_strdup_printf("=%s", session_name);
        char *argv[] = {GHOSTTY_BIN, "-e", TMUX_BIN, "attach-session", "-t",
                        attach_target, NULL};
        pid_t pid = fork();
        if (pid == 0) {
            setsid();
            int fd = open("/dev/null", O_RDWR);
            if (fd >= 0) {
                dup2(fd, STDIN_FILENO);
                dup2(fd, STDOUT_FILENO);
                dup2(fd, STDERR_FILENO);
                if (fd > STDERR_FILENO) {
                    close(fd);
                }
            }
            execve(GHOSTTY_BIN, argv, envp);
            _exit(127);
        }
        g_strfreev(envp);
        g_free(attach_target);
    }

    /* The session item owns a copy of the session name. */
    g_ptr_array_unref(tmux_clients);
    g_ptr_array_unref(hypr_clients);
    g_free(active_workspace_name);
    g_free(target);
}

static GPtrArray *tmux_load_items(const char *sort_key) {
    GPtrArray *items = g_ptr_array_new_with_free_func(picker_item_free);
    GPtrArray *sessions = list_tmux_sessions();
    if (sessions->len == 0) {
        g_ptr_array_unref(sessions);
        return items;
    }
    GHashTable *panes = list_tmux_panes();
    GHashTable *prompt_cache =
        g_hash_table_new_full(g_str_hash, g_str_equal, g_free, g_free);
    time_t now = time(NULL);
    TmuxEntry *entries = g_new0(TmuxEntry, sessions->len);
    const char *effective_sort = sort_key ? sort_key : "recent";
    for (guint i = 0; i < sessions->len; i++) {
        TmuxSession *session = g_ptr_array_index(sessions, i);
        GPtrArray *session_panes = g_hash_table_lookup(panes, session->name);
        if (!session_panes) {
            session_panes = g_ptr_array_new();
        }
        PickerItem *item =
            build_tmux_item(session, session_panes, effective_sort, now, prompt_cache);
        /* Install the default action here with its own owned session name. */
        item->default_action = tmux_activate_session_cb;
        item->default_data = g_strdup(session->name);
        item->default_destroy = g_free;
        entries[i].item = item;
        entries[i].created = session->created;
        entries[i].timestamp = session->created;
        if (session->activity > entries[i].timestamp) {
            entries[i].timestamp = session->activity;
        }
        if (session->last_attached > entries[i].timestamp) {
            entries[i].timestamp = session->last_attached;
        }
        if (!g_hash_table_lookup(panes, session->name)) {
            g_ptr_array_free(session_panes, TRUE);
        }
    }
    if (strcmp(effective_sort, "name") == 0) {
        tmux_sort_mode = 2;
    } else if (strcmp(effective_sort, "created") == 0) {
        tmux_sort_mode = 1;
    } else {
        tmux_sort_mode = 0;
    }
    qsort(entries, sessions->len, sizeof(TmuxEntry), tmux_entry_cmp);
    for (guint i = 0; i < sessions->len; i++) {
        g_ptr_array_add(items, entries[i].item);
    }
    g_free(entries);
    g_hash_table_unref(prompt_cache);
    g_hash_table_unref(panes);
    g_ptr_array_unref(sessions);
    return items;
}

/* -------------------------------------------------------------------------- */
/* NordVPN countries provider                                                  */
/* -------------------------------------------------------------------------- */

static void vpn_activate_country_cb(gpointer data) {
    const char *country = data;
    if (!country || !*country) {
        return;
    }
    printf("%s\n", country);
    fflush(stdout);
}

static int vpn_item_cmp(gconstpointer a, gconstpointer b) {
    const PickerItem *ia = *(PickerItem * const *)a;
    const PickerItem *ib = *(PickerItem * const *)b;
    return compare_ci(ia->title, ib->title);
}

static GPtrArray *vpn_load_items(const char *sort_key) {
    (void)sort_key;
    GPtrArray *items = g_ptr_array_new_with_free_func(picker_item_free);
    const char *argv[] = {NORDVPN_BIN, "countries", NULL};
    gboolean ok = FALSE;
    char *out = run_capture(argv, &ok);
    if (!ok || !out || !*out) {
        g_free(out);
        return items;
    }
    gchar **lines = g_strsplit(out, "\n", -1);
    for (guint i = 0; lines[i]; i++) {
        char *country = clean_text(lines[i], -1, FALSE);
        if (!country || !*country) {
            g_free(country);
            continue;
        }
        PickerItem *item = picker_item_new();
        picker_item_set_strings(item, country, country, "", "");
        picker_item_add_action(item, "Connect", vpn_activate_country_cb,
                               g_strdup(country), g_free);
        item->default_action = vpn_activate_country_cb;
        item->default_data = g_strdup(country);
        item->default_destroy = g_free;
        g_ptr_array_add(items, item);
        g_free(country);
    }
    g_strfreev(lines);
    g_free(out);
    g_ptr_array_sort(items, vpn_item_cmp);
    return items;
}

/* -------------------------------------------------------------------------- */
/* Provider registry                                                           */
/* -------------------------------------------------------------------------- */

static PickerProvider applications_provider = {
    .name = "applications",
    .title = "Applications",
    .placeholder = "Search applications",
    .badge = "Apps",
    .width = 760,
    .height = 520,
    .load_items = applications_load_items,
};

static PickerProvider tmux_provider = {
    .name = "tmux-sessions",
    .title = "Tmux sessions",
    .placeholder = "Search tmux sessions",
    .badge = "Sessions",
    .width = 960,
    .height = 620,
    .load_items = tmux_load_items,
};

static PickerProvider vpn_provider = {
    .name = "vpn-countries",
    .title = "NordVPN countries",
    .placeholder = "Search countries",
    .badge = "Countries",
    .width = 760,
    .height = 520,
    .load_items = vpn_load_items,
};

static PickerProvider *find_provider(const char *name) {
    if (strcmp(name, applications_provider.name) == 0) {
        return &applications_provider;
    }
    if (strcmp(name, tmux_provider.name) == 0) {
        return &tmux_provider;
    }
    if (strcmp(name, vpn_provider.name) == 0) {
        return &vpn_provider;
    }
    return NULL;
}

/* -------------------------------------------------------------------------- */
/* Picker UI                                                                   */
/* -------------------------------------------------------------------------- */

typedef struct RowData RowData;
typedef struct AppState AppState;

typedef struct {
    RowData *row;
    GtkWidget *button;
    PickerAction *action;
} Target;

typedef struct {
    PickerDetail *detail;
    GtkWidget *row_widget;
    GtkWidget *label_widget;
    GtkWidget *value_label;
    gboolean loaded;
} DetailWidget;

typedef struct {
    GtkWidget *button;
    PickerAction *action;
} ButtonData;

struct RowData {
    AppState *state;
    PickerItem *item;
    GtkWidget *row;
    GtkWidget *body;
    GtkWidget *header;
    GtkWidget *title_label;
    GtkWidget *date_label;
    GtkWidget *panel;
    GtkWidget *chevron_box;
    GtkWidget *chevron_image;
    gboolean expandable;
    gboolean expanded;
    gboolean details_built;
    gboolean visible;
    GPtrArray *buttons;
    GPtrArray *detail_widgets;
    char *search_blob;
};

struct AppState {
    PickerProvider *provider;
    GPtrArray *items;
    GtkWidget *window;
    GtkWidget *search_header;
    GtkWidget *search;
    GtkWidget *search_placeholder;
    GtkWidget *scroll;
    GtkWidget *listbox;
    GtkSizeGroup *date_group;
    GtkSizeGroup *window_group;
    GtkSizeGroup *status_group;
    GPtrArray *rows;
    GPtrArray *targets;
    RowData *current_row;
    GtkWidget *current_button;
    PickerAction *current_action;
    int title_width;
    int detail_label_width;
    gboolean css_loaded;
    gboolean remaining_scheduled;
};

typedef struct {
    AppState *state;
    PickerActionFn callback;
    gpointer data;
} PendingAction;

typedef struct {
    PickerProvider *provider;
    const char *sort;
    GPtrArray *items;
    GThread *thread;
} LoaderState;

static LoaderState loader_state;

static gpointer loader_thread_fn(gpointer data) {
    LoaderState *loader = data;
    loader->items = loader->provider->load_items(loader->sort);
    return NULL;
}

static void picker_ensure_all_rows(AppState *state);
static gboolean picker_first_draw_after(GtkWidget *widget, cairo_t *cr,
                                        gpointer data);

static void row_data_free(gpointer data) {
    RowData *row = data;
    if (!row) {
        return;
    }
    g_free(row->search_blob);
    if (row->buttons) {
        g_ptr_array_unref(row->buttons);
    }
    if (row->detail_widgets) {
        g_ptr_array_unref(row->detail_widgets);
    }
    g_free(row);
}

static void target_free(gpointer data) {
    g_free(data);
}

static void detail_widget_free(gpointer data) {
    g_free(data);
}

static void button_data_free(gpointer data) {
    g_free(data);
}

static gboolean pending_action_run(gpointer data) {
    PendingAction *pending = data;
    if (pending->callback) {
        pending->callback(pending->data);
    }
    gtk_main_quit();
    g_free(pending);
    return G_SOURCE_REMOVE;
}

static void finish_picker(AppState *state, PickerActionFn callback, gpointer data) {
    GtkWidget *window = state->window;
    state->window = NULL;
    if (window) {
        gtk_widget_destroy(window);
    }
    if (callback) {
        PendingAction *pending = g_new0(PendingAction, 1);
        pending->state = state;
        pending->callback = callback;
        pending->data = data;
        g_timeout_add(30, pending_action_run, pending);
    } else {
        gtk_main_quit();
    }
}

static void update_highlight(AppState *state) {
    for (guint i = 0; i < state->rows->len; i++) {
        RowData *row = g_ptr_array_index(state->rows, i);
        GtkStyleContext *header_ctx = gtk_widget_get_style_context(row->header);
        if (state->current_row == row && state->current_button == NULL) {
            gtk_style_context_add_class(header_ctx, "focused");
        } else {
            gtk_style_context_remove_class(header_ctx, "focused");
        }
        if (row->chevron_image) {
            gtk_widget_queue_draw(row->chevron_image);
        }
        for (guint j = 0; j < row->buttons->len; j++) {
            ButtonData *button = g_ptr_array_index(row->buttons, j);
            GtkStyleContext *context = gtk_widget_get_style_context(button->button);
            if (state->current_row == row &&
                state->current_button == button->button) {
                gtk_style_context_add_class(context, "focused");
            } else {
                gtk_style_context_remove_class(context, "focused");
            }
        }
    }
}

static gboolean ensure_visible_idle(gpointer data) {
    Target *target = data;
    AppState *state = target->row->state;
    if (state->window && state->current_row == target->row &&
        state->current_button == target->button) {
        GtkWidget *widget =
            target->button ? target->button : target->row->header;
        int x = 0, y = 0;
        if (gtk_widget_translate_coordinates(widget, state->listbox, 0, 0, &x, &y)) {
            int height = gtk_widget_get_allocated_height(widget);
            GtkAdjustment *adjustment =
                gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(state->scroll));
            double top = gtk_adjustment_get_value(adjustment);
            double page = gtk_adjustment_get_page_size(adjustment);
            const int margin = 8;
            if (y < top) {
                gtk_adjustment_set_value(adjustment, MAX(0, y - margin));
            } else if (y + height > top + page) {
                gtk_adjustment_set_value(adjustment, y + height - page + margin);
            }
        }
    }
    g_free(target);
    return G_SOURCE_REMOVE;
}

static void ensure_target_visible(AppState *state) {
    if (!state->current_row) {
        return;
    }
    GtkWidget *widget = state->current_button
                            ? state->current_button
                            : state->current_row->header;
    int x = 0, y = 0;
    if (gtk_widget_translate_coordinates(widget, state->listbox, 0, 0, &x, &y)) {
        int height = gtk_widget_get_allocated_height(widget);
        GtkAdjustment *adjustment =
            gtk_scrolled_window_get_vadjustment(GTK_SCROLLED_WINDOW(state->scroll));
        double top = gtk_adjustment_get_value(adjustment);
        double page = gtk_adjustment_get_page_size(adjustment);
        const int margin = 8;
        if (y < top) {
            gtk_adjustment_set_value(adjustment, MAX(0, y - margin));
        } else if (y + height > top + page) {
            gtk_adjustment_set_value(adjustment, y + height - page + margin);
        }
    }
    Target *target = g_new0(Target, 1);
    target->row = state->current_row;
    target->button = state->current_button;
    target->action = state->current_action;
    g_idle_add(ensure_visible_idle, target);
}

static gboolean target_exists(AppState *state, RowData *row, GtkWidget *button) {
    for (guint i = 0; i < state->targets->len; i++) {
        Target *target = g_ptr_array_index(state->targets, i);
        if (target->row == row && target->button == button) {
            return TRUE;
        }
    }
    return FALSE;
}

static void update_highlight_forward(AppState *state);

static void rebuild_targets(AppState *state) {
    g_ptr_array_set_size(state->targets, 0);
    for (guint i = 0; i < state->rows->len; i++) {
        RowData *row = g_ptr_array_index(state->rows, i);
        if (!row->visible) {
            continue;
        }
        Target *header_target = g_new0(Target, 1);
        header_target->row = row;
        g_ptr_array_add(state->targets, header_target);
        if (row->expanded) {
            for (guint j = 0; j < row->buttons->len; j++) {
                ButtonData *button = g_ptr_array_index(row->buttons, j);
                Target *button_target = g_new0(Target, 1);
                button_target->row = row;
                button_target->button = button->button;
                button_target->action = button->action;
                g_ptr_array_add(state->targets, button_target);
            }
        }
    }
    if (!target_exists(state, state->current_row, state->current_button)) {
        RowData *replacement = NULL;
        if (state->current_row && state->current_row->visible &&
            g_ptr_array_find(state->rows, state->current_row, NULL)) {
            replacement = state->current_row;
        }
        if (!replacement) {
            for (guint i = 0; i < state->rows->len; i++) {
                RowData *row = g_ptr_array_index(state->rows, i);
                if (row->visible) {
                    replacement = row;
                    break;
                }
            }
        }
        state->current_row = replacement;
        state->current_button = NULL;
        state->current_action = NULL;
    } else {
        for (guint i = 0; i < state->targets->len; i++) {
            Target *target = g_ptr_array_index(state->targets, i);
            if (target->row == state->current_row &&
                target->button == state->current_button) {
                state->current_action = target->action;
                break;
            }
        }
    }
    update_highlight_forward(state);
}

static void update_highlight_forward(AppState *state) {
    update_highlight(state);
}

static void set_current_target(AppState *state, RowData *row, GtkWidget *button,
                               PickerAction *action) {
    if (row && !row->visible) {
        row = NULL;
        button = NULL;
        action = NULL;
    }
    state->current_row = row;
    state->current_button = button;
    state->current_action = action;
    update_highlight(state);
    ensure_target_visible(state);
}

static void move_target(AppState *state, int delta) {
    if (state->targets->len == 0) {
        return;
    }
    int index = -1;
    for (guint i = 0; i < state->targets->len; i++) {
        Target *target = g_ptr_array_index(state->targets, i);
        if (target->row == state->current_row &&
            target->button == state->current_button) {
            index = (int)i;
            break;
        }
    }
    if (index == -1) {
        index = delta > 0 ? 0 : (int)state->targets->len - 1;
    } else {
        index = CLAMP(index + delta, 0, (int)state->targets->len - 1);
    }
    Target *target = g_ptr_array_index(state->targets, index);
    set_current_target(state, target->row, target->button, target->action);
}

static void activate_target(AppState *state) {
    if (!state->current_row) {
        return;
    }
    if (state->current_action) {
        finish_picker(state, state->current_action->callback,
                      state->current_action->data);
        return;
    }
    PickerItem *item = state->current_row->item;
    if (item && item->default_action) {
        finish_picker(state, item->default_action, item->default_data);
    }
}

static void load_lazy_details(RowData *row) {
    for (guint i = 0; i < row->detail_widgets->len; i++) {
        DetailWidget *widget = g_ptr_array_index(row->detail_widgets, i);
        if (widget->loaded || !widget->detail->loader) {
            continue;
        }
        char *text = widget->detail->loader(widget->detail->data);
        widget->loaded = TRUE;
        widget->detail->loaded = TRUE;
        if (!text) {
            text = g_strdup("");
        }
        if (*text) {
            g_free(widget->detail->text);
            widget->detail->text = g_strdup(text);
        }
        g_free(text);
        if (widget->detail->text && *widget->detail->text) {
            gtk_label_set_text(GTK_LABEL(widget->value_label),
                               widget->detail->text);
            gtk_widget_set_no_show_all(widget->row_widget, FALSE);
            gtk_widget_show(widget->row_widget);
        } else {
            gtk_widget_hide(widget->row_widget);
        }
    }
    char *folded = item_search_folded(row->item);
    g_free(row->search_blob);
    row->search_blob = folded;
}

static DetailWidget *add_detail_widget(RowData *row, PickerDetail *detail) {
    GtkWidget *detail_row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 12);
    GtkWidget *label = gtk_label_new(detail->label);
    gtk_style_context_add_class(gtk_widget_get_style_context(label),
                                "detail-label");
    gtk_label_set_xalign(GTK_LABEL(label), 0);
    gtk_widget_set_valign(label, GTK_ALIGN_START);
    if (row->state->detail_label_width > 0) {
        gtk_label_set_width_chars(GTK_LABEL(label), row->state->detail_label_width);
    }
    gtk_box_pack_start(GTK_BOX(detail_row), label, FALSE, FALSE, 0);

    GtkWidget *value = gtk_label_new(detail->text ? detail->text : "");
    gtk_style_context_add_class(gtk_widget_get_style_context(value),
                                "detail-value");
    gtk_label_set_xalign(GTK_LABEL(value), 0);
    gtk_label_set_line_wrap(GTK_LABEL(value), TRUE);
    gtk_label_set_line_wrap_mode(GTK_LABEL(value), PANGO_WRAP_WORD_CHAR);
    gtk_widget_set_valign(value, GTK_ALIGN_START);
    gtk_widget_set_hexpand(value, TRUE);
    gtk_box_pack_start(GTK_BOX(detail_row), value, TRUE, TRUE, 0);

    DetailWidget *widget = g_new0(DetailWidget, 1);
    widget->detail = detail;
    widget->row_widget = detail_row;
    widget->label_widget = label;
    widget->value_label = value;
    if (!detail->text && detail->loader) {
        widget->loaded = FALSE;
        gtk_widget_set_no_show_all(detail_row, TRUE);
        gtk_widget_hide(detail_row);
    } else {
        widget->loaded = TRUE;
    }
    g_ptr_array_add(row->detail_widgets, widget);
    gtk_box_pack_start(GTK_BOX(row->panel), detail_row, FALSE, FALSE, 0);
    return widget;
}

static void on_action_clicked(GtkButton *button, gpointer data) {
    RowData *row = data;
    PickerAction *action = g_object_get_data(G_OBJECT(button), "picker-action");
    if (action) {
        finish_picker(row->state, action->callback, action->data);
    }
}

static void build_detail_panel(RowData *row) {
    if (row->details_built) {
        return;
    }
    row->details_built = TRUE;
    PickerItem *item = row->item;
    for (guint i = 0; i < item->details->len; i++) {
        PickerDetail *detail = g_ptr_array_index(item->details, i);
        add_detail_widget(row, detail);
    }
    for (guint i = 0; i < item->actions->len; i++) {
        PickerAction *action = g_ptr_array_index(item->actions, i);
        GtkWidget *button = gtk_button_new();
        gtk_style_context_add_class(gtk_widget_get_style_context(button),
                                    "action-row");
        gtk_button_set_relief(GTK_BUTTON(button), GTK_RELIEF_NONE);
        gtk_widget_set_focus_on_click(button, FALSE);
        gtk_widget_set_can_focus(button, FALSE);
        GtkWidget *label = gtk_label_new(action->label);
        gtk_label_set_xalign(GTK_LABEL(label), 0);
        gtk_widget_set_hexpand(label, TRUE);
        gtk_container_add(GTK_CONTAINER(button), label);
        g_object_set_data(G_OBJECT(button), "picker-action", action);
        g_signal_connect(button, "clicked", G_CALLBACK(on_action_clicked), row);
        ButtonData *button_data = g_new0(ButtonData, 1);
        button_data->button = button;
        button_data->action = action;
        g_ptr_array_add(row->buttons, button_data);
        gtk_box_pack_start(GTK_BOX(row->panel), button, FALSE, FALSE, 0);
    }
    gtk_widget_show_all(row->panel);
}

static gboolean picker_relayout_idle(gpointer data) {
    GtkWidget *listbox = GTK_WIDGET(data);
    if (GTK_IS_WIDGET(listbox)) {
        gtk_widget_queue_resize(listbox);
    }
    g_object_unref(listbox);
    return G_SOURCE_REMOVE;
}

static void align_detail_columns(RowData *row) {
    if (!row || !row->panel || !row->title_label || !row->date_label) {
        return;
    }
    int title_width = gtk_widget_get_allocated_width(row->title_label);
    if (title_width <= 0) {
        return;
    }
    /* Header gap is 8px, detail row gap is 12px. */
    int label_width = title_width - 4;
    if (label_width < 56) {
        label_width = 56;
    }
    for (guint i = 0; i < row->detail_widgets->len; i++) {
        DetailWidget *widget = g_ptr_array_index(row->detail_widgets, i);
        if (widget->label_widget) {
            gtk_widget_set_size_request(widget->label_widget, label_width, -1);
        }
    }
}

static void update_row_height(RowData *row) {
    if (!row || !row->row) {
        return;
    }
    if (!row->expanded || !row->panel) {
        gtk_widget_set_size_request(row->row, -1, -1);
        return;
    }
    int width = gtk_widget_get_allocated_width(row->row);
    if (width <= 0) {
        width = row->state->provider->width - 24;
    }
    int min_h = 0;
    int nat_h = 0;
    gtk_widget_get_preferred_height_for_width(row->row, width, &min_h, &nat_h);
    if (nat_h > 0) {
        gtk_widget_set_size_request(row->row, -1, nat_h);
    }
}

static void toggle_expand(RowData *row) {
    if (!row->expandable) {
        return;
    }
    if (!row->expanded) {
        gtk_style_context_add_class(gtk_widget_get_style_context(row->body),
                                    "expanded");
        if (!row->panel) {
            row->panel = gtk_box_new(GTK_ORIENTATION_VERTICAL, 8);
            gtk_style_context_add_class(gtk_widget_get_style_context(row->panel),
                                        "detail-panel");
            gtk_box_pack_start(GTK_BOX(row->body), row->panel, FALSE, TRUE, 0);
        }
        build_detail_panel(row);
        load_lazy_details(row);
        gtk_widget_show_all(row->panel);
        row->expanded = TRUE;
        align_detail_columns(row);
        update_row_height(row);
        g_idle_add(picker_relayout_idle, g_object_ref(row->state->listbox));
    } else {
        row->expanded = FALSE;
        gtk_widget_hide(row->panel);
        gtk_style_context_remove_class(gtk_widget_get_style_context(row->body),
                                       "expanded");
        update_row_height(row);
        g_idle_add(picker_relayout_idle, g_object_ref(row->state->listbox));
    }
    if (row->chevron_image) {
        gtk_widget_queue_draw(row->chevron_image);
    }
    rebuild_targets(row->state);
    if (row->state->current_row == row) {
        ensure_target_visible(row->state);
    }
}

static void on_header_pressed(GtkGestureMultiPress *gesture, gint n_press,
                              gdouble x, gdouble y, gpointer data) {
    (void)gesture;
    (void)x;
    (void)y;
    RowData *row = data;
    AppState *state = row->state;
    set_current_target(state, row, NULL, NULL);
    if (n_press == 1) {
        if (row->expandable) {
            toggle_expand(row);
        }
    } else {
        activate_target(state);
    }
}

static void on_search_changed(GtkEditable *editable, gpointer data) {
    AppState *state = data;
    picker_ensure_all_rows(state);
    if (state->search_placeholder) {
        gtk_widget_set_visible(state->search_placeholder,
                               gtk_entry_get_text_length(GTK_ENTRY(editable)) == 0);
    }
    const char *query = gtk_entry_get_text(GTK_ENTRY(editable));
    char *folded = g_utf8_casefold(query ? query : "", -1);
    gchar **tokens = g_strsplit_set(folded, " \t\r\n", -1);
    gboolean has_tokens = FALSE;
    for (guint i = 0; tokens[i]; i++) {
        if (*tokens[i]) {
            has_tokens = TRUE;
            break;
        }
    }
    for (guint i = 0; i < state->rows->len; i++) {
        RowData *row = g_ptr_array_index(state->rows, i);
        gboolean match = TRUE;
        if (has_tokens) {
            for (guint t = 0; tokens[t]; t++) {
                if (!*tokens[t]) {
                    continue;
                }
                if (!strstr(row->search_blob, tokens[t])) {
                    match = FALSE;
                    break;
                }
            }
        }
        row->visible = match;
        gtk_widget_set_visible(row->row, match);
    }
    g_strfreev(tokens);
    g_free(folded);
    rebuild_targets(state);
    if (!state->current_row || !state->current_row->visible) {
        RowData *first = NULL;
        for (guint i = 0; i < state->rows->len; i++) {
            RowData *row = g_ptr_array_index(state->rows, i);
            if (row->visible) {
                first = row;
                break;
            }
        }
        set_current_target(state, first, NULL, NULL);
    } else {
        update_highlight(state);
        ensure_target_visible(state);
    }
}

static gboolean on_search_focus_in(GtkWidget *widget, GdkEventFocus *event,
                                   gpointer data) {
    (void)widget;
    (void)event;
    AppState *state = data;
    gtk_style_context_add_class(gtk_widget_get_style_context(state->search_header),
                                "focused");
    return FALSE;
}

static gboolean on_search_focus_out(GtkWidget *widget, GdkEventFocus *event,
                                    gpointer data) {
    (void)widget;
    (void)event;
    AppState *state = data;
    gtk_style_context_remove_class(
        gtk_widget_get_style_context(state->search_header), "focused");
    return FALSE;
}

static gboolean on_key_pressed(GtkEventControllerKey *controller, guint keyval,
                               guint keycode, GdkModifierType modifiers,
                               gpointer data) {
    (void)controller;
    (void)keycode;
    (void)modifiers;
    AppState *state = data;
    if (keyval == GDK_KEY_Escape) {
        finish_picker(state, NULL, NULL);
        return TRUE;
    }
    if (state->rows->len < state->items->len) {
        picker_ensure_all_rows(state);
    }
    if (keyval == GDK_KEY_Down) {
        move_target(state, 1);
        return TRUE;
    }
    if (keyval == GDK_KEY_Up) {
        move_target(state, -1);
        return TRUE;
    }
    if (keyval == GDK_KEY_Return || keyval == GDK_KEY_KP_Enter) {
        activate_target(state);
        return TRUE;
    }
    if (keyval == GDK_KEY_Tab) {
        if (state->current_row) {
            if (state->current_button == NULL && state->current_row->expandable) {
                toggle_expand(state->current_row);
            } else if (state->current_button != NULL) {
                set_current_target(state, state->current_row, NULL, NULL);
            }
        }
        return TRUE;
    }
    if (keyval == GDK_KEY_Right || keyval == GDK_KEY_Left) {
        if (!state->current_row || state->current_button != NULL ||
            !state->current_row->expandable) {
            return FALSE;
        }
        if (gtk_widget_has_focus(state->search)) {
            const char *text = gtk_entry_get_text(GTK_ENTRY(state->search));
            gint pos = gtk_editable_get_position(GTK_EDITABLE(state->search));
            gint len = gtk_entry_get_text_length(GTK_ENTRY(state->search));
            if (keyval == GDK_KEY_Right && text && *text && pos < len) {
                return FALSE;
            }
            if (keyval == GDK_KEY_Left && text && *text && pos > 0) {
                return FALSE;
            }
        }
        gboolean want_expand = keyval == GDK_KEY_Right;
        if (state->current_row->expanded != want_expand) {
            toggle_expand(state->current_row);
        }
        return TRUE;
    }
    if (keyval == GDK_KEY_space && !gtk_widget_has_focus(state->search)) {
        if (state->current_row && state->current_button == NULL &&
            state->current_row->expandable) {
            toggle_expand(state->current_row);
        }
        return TRUE;
    }
    return FALSE;
}

static gboolean draw_search_icon(GtkWidget *widget, cairo_t *cr, gpointer data) {
    (void)data;
    double width = gtk_widget_get_allocated_width(widget);
    double height = gtk_widget_get_allocated_height(widget);
    double cx = width / 2.0 - 1.0;
    double cy = height / 2.0 - 1.0;
    cairo_set_source_rgb(cr, 0x38 / 255.0, 0xbd / 255.0, 0xf8 / 255.0);
    cairo_set_line_width(cr, 1.6);
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
    cairo_arc(cr, cx, cy, 4.5, 0, 2 * G_PI);
    cairo_stroke(cr);
    cairo_move_to(cr, cx + 3.2, cy + 3.2);
    cairo_line_to(cr, cx + 6.5, cy + 6.5);
    cairo_stroke(cr);
    return FALSE;
}

static gboolean on_backdrop_pressed(GtkWidget *widget, GdkEventButton *event,
                                    gpointer data) {
    (void)widget;
    (void)event;
    finish_picker(data, NULL, NULL);
    return TRUE;
}

static gboolean on_delete_event(GtkWidget *widget, GdkEvent *event, gpointer data) {
    (void)widget;
    (void)event;
    finish_picker(data, NULL, NULL);
    return TRUE;
}

static gboolean draw_chevron(GtkWidget *widget, cairo_t *cr, gpointer data) {
    RowData *row = data;
    AppState *state = row->state;
    double width = gtk_widget_get_allocated_width(widget);
    double height = gtk_widget_get_allocated_height(widget);
    double cx = width / 2.0;
    double cy = height / 2.0;
    gboolean focused =
        state->current_row == row && state->current_button == NULL;
    if (focused || row->expanded) {
        cairo_set_source_rgb(cr, 0x38 / 255.0, 0xbd / 255.0, 0xf8 / 255.0);
    } else {
        cairo_set_source_rgb(cr, 0x64 / 255.0, 0x74 / 255.0, 0x8b / 255.0);
    }
    cairo_set_line_width(cr, 1.8);
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
    cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND);
    if (row->expanded) {
        cairo_move_to(cr, cx - 4.5, cy - 2.5);
        cairo_line_to(cr, cx, cy + 2.5);
        cairo_line_to(cr, cx + 4.5, cy - 2.5);
    } else {
        cairo_move_to(cr, cx - 2.5, cy - 4.5);
        cairo_line_to(cr, cx + 2.5, cy);
        cairo_line_to(cr, cx - 2.5, cy + 4.5);
    }
    cairo_stroke(cr);
    return FALSE;
}

static void set_tabular_figures(GtkWidget *label) {
    PangoAttrList *attrs = pango_attr_list_new();
    pango_attr_list_insert(attrs, pango_attr_font_features_new("tnum"));
    gtk_label_set_attributes(GTK_LABEL(label), attrs);
    pango_attr_list_unref(attrs);
}

static GtkWidget *create_meta_label(const char *text, const char *extra_class,
                                    GtkSizeGroup *group, gboolean expand,
                                    gboolean tabular) {
    GtkWidget *label = gtk_label_new(text ? text : "");
    GtkStyleContext *ctx = gtk_widget_get_style_context(label);
    gtk_style_context_add_class(ctx, "row-meta");
    if (extra_class && *extra_class) {
        gtk_style_context_add_class(ctx, extra_class);
    }
    gtk_label_set_xalign(GTK_LABEL(label), 0.0);
    gtk_widget_set_valign(label, GTK_ALIGN_CENTER);
    if (group) {
        gtk_size_group_add_widget(group, label);
    }
    if (tabular) {
        set_tabular_figures(label);
    }
    if (expand) {
        gtk_widget_set_hexpand(label, TRUE);
        gtk_label_set_ellipsize(GTK_LABEL(label), PANGO_ELLIPSIZE_END);
    }
    return label;
}

static void add_footer_hint(GtkWidget *box, const char *key, const char *text) {
    GtkWidget *hint = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_style_context_add_class(gtk_widget_get_style_context(hint), "footer-hint");
    GtkWidget *kbd = gtk_label_new(key);
    gtk_style_context_add_class(gtk_widget_get_style_context(kbd), "kbd");
    gtk_box_pack_start(GTK_BOX(hint), kbd, FALSE, FALSE, 0);
    GtkWidget *label = gtk_label_new(text);
    gtk_style_context_add_class(gtk_widget_get_style_context(label), "footer-text");
    gtk_widget_set_margin_start(label, 5);
    gtk_box_pack_start(GTK_BOX(hint), label, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(box), hint, FALSE, FALSE, 0);
}

static RowData *build_row(AppState *state, PickerItem *item) {
    RowData *row = g_new0(RowData, 1);
    row->state = state;
    row->item = item;
    row->visible = TRUE;
    row->buttons = g_ptr_array_new_with_free_func(button_data_free);
    row->detail_widgets = g_ptr_array_new_with_free_func(detail_widget_free);

    GtkWidget *list_row = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    row->row = list_row;
    gtk_style_context_add_class(gtk_widget_get_style_context(list_row),
                                "picker-row");
    gtk_widget_set_can_focus(list_row, FALSE);

    gboolean expandable = item->details->len > 0 || item->actions->len > 0;
    row->expandable = expandable;
    if (expandable) {
        row->body = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
        gtk_style_context_add_class(gtk_widget_get_style_context(row->body),
                                    "row-body");
        gtk_container_add(GTK_CONTAINER(list_row), row->body);
    }

    GtkWidget *header_event = gtk_event_box_new();
    gtk_event_box_set_visible_window(GTK_EVENT_BOX(header_event), TRUE);
    gtk_widget_set_can_focus(header_event, FALSE);
    GtkWidget *header = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_style_context_add_class(gtk_widget_get_style_context(header), "row-header");
    gtk_container_add(GTK_CONTAINER(header_event), header);
    if (row->body) {
        gtk_box_pack_start(GTK_BOX(row->body), header_event, FALSE, TRUE, 0);
    } else {
        gtk_container_add(GTK_CONTAINER(list_row), header_event);
    }
    row->header = header;
    if (expandable) {
        GtkWidget *chevron = gtk_drawing_area_new();
        gtk_style_context_add_class(gtk_widget_get_style_context(chevron),
                                    "chevron");
        gtk_widget_set_valign(chevron, GTK_ALIGN_CENTER);
        gtk_widget_set_halign(chevron, GTK_ALIGN_CENTER);
        gtk_widget_set_size_request(chevron, 22, 22);
        g_signal_connect(chevron, "draw", G_CALLBACK(draw_chevron), row);
        gtk_box_pack_start(GTK_BOX(header), chevron, FALSE, FALSE, 0);
        row->chevron_image = chevron;
    } else {
        GtkWidget *spacer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
        gtk_style_context_add_class(gtk_widget_get_style_context(spacer),
                                    "chevron-spacer");
        gtk_widget_set_size_request(spacer, 22, 22);
        gtk_box_pack_start(GTK_BOX(header), spacer, FALSE, FALSE, 0);
    }

    if (item->icon && *item->icon) {
        GtkWidget *icon = gtk_image_new_from_file(item->icon);
        gtk_image_set_pixel_size(GTK_IMAGE(icon), 22);
        gtk_widget_set_valign(icon, GTK_ALIGN_CENTER);
        gtk_box_pack_start(GTK_BOX(header), icon, FALSE, FALSE, 0);
    }

    gboolean has_meta = item->meta && *item->meta;
    GtkWidget *title = gtk_label_new(item->title);
    row->title_label = title;
    gtk_style_context_add_class(gtk_widget_get_style_context(title), "row-title");
    gtk_label_set_xalign(GTK_LABEL(title), 0);
    if (state->title_width > 0) {
        gtk_label_set_width_chars(GTK_LABEL(title), state->title_width);
        gtk_label_set_max_width_chars(GTK_LABEL(title), state->title_width);
        gtk_widget_set_size_request(title, 140, -1);
    }
    gtk_label_set_ellipsize(GTK_LABEL(title), PANGO_ELLIPSIZE_END);
    if (has_meta) {
        gtk_widget_set_hexpand(title, FALSE);
        gtk_box_pack_start(GTK_BOX(header), title, FALSE, FALSE, 0);
    } else {
        gtk_widget_set_hexpand(title, TRUE);
        gtk_box_pack_start(GTK_BOX(header), title, TRUE, TRUE, 0);
    }

    if (has_meta) {
        gchar **cols = g_strsplit(item->meta, "\t", -1);
        guint ncols = g_strv_length(cols);
        if (ncols >= 4) {
            GtkWidget *date = create_meta_label(cols[0], "row-date",
                                                state->date_group, FALSE, TRUE);
            row->date_label = date;
            gtk_box_pack_start(GTK_BOX(header), date, FALSE, FALSE, 0);
            GtkWidget *windows = create_meta_label(cols[1], "row-windows",
                                                   state->window_group, FALSE, TRUE);
            gtk_box_pack_start(GTK_BOX(header), windows, FALSE, FALSE, 0);
            GtkWidget *status = create_meta_label(cols[2], "row-status",
                                                  state->status_group, FALSE, FALSE);
            gtk_style_context_add_class(
                gtk_widget_get_style_context(status),
                strcmp(cols[2], "attached") == 0 ? "attached" : "detached");
            gtk_box_pack_start(GTK_BOX(header), status, FALSE, FALSE, 0);
            GtkWidget *context = create_meta_label(cols[3], "row-context", NULL,
                                                   TRUE, FALSE);
            gtk_box_pack_start(GTK_BOX(header), context, TRUE, TRUE, 0);
        } else {
            GtkWidget *meta = create_meta_label(item->meta, "", NULL, TRUE, FALSE);
            gtk_box_pack_start(GTK_BOX(header), meta, TRUE, TRUE, 0);
        }
        g_strfreev(cols);
    }

    GtkGesture *click = gtk_gesture_multi_press_new(header_event);
    gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(click), GDK_BUTTON_PRIMARY);
    gtk_event_controller_set_propagation_phase(GTK_EVENT_CONTROLLER(click),
                                               GTK_PHASE_CAPTURE);
    g_signal_connect(click, "pressed", G_CALLBACK(on_header_pressed), row);
    gtk_widget_add_events(header_event, GDK_BUTTON_PRESS_MASK);

    row->search_blob = item_search_folded(item);
    return row;
}

static void picker_ensure_all_rows(AppState *state) {
    if (!state->window || state->rows->len >= state->items->len) {
        return;
    }
    for (guint i = state->rows->len; i < state->items->len; i++) {
        PickerItem *item = g_ptr_array_index(state->items, i);
        RowData *row = build_row(state, item);
        g_ptr_array_add(state->rows, row);
        gtk_container_add(GTK_CONTAINER(state->listbox), row->row);
    }
    rebuild_targets(state);
}

static gboolean picker_build_remaining_idle(gpointer data) {
    AppState *state = data;
    state->remaining_scheduled = FALSE;
    if (state->window && state->rows->len < state->items->len) {
        picker_ensure_all_rows(state);
    }
    return G_SOURCE_REMOVE;
}

static gboolean picker_first_draw_after(GtkWidget *widget, cairo_t *cr,
                                        gpointer data) {
    (void)widget;
    (void)cr;
    AppState *state = data;
    if (!state->remaining_scheduled && state->rows->len < state->items->len) {
        state->remaining_scheduled = TRUE;
        g_idle_add_full(G_PRIORITY_LOW, picker_build_remaining_idle, state, NULL);
    }
    return FALSE;
}

static void load_css(AppState *state) {
    if (state->css_loaded) {
        return;
    }
    GtkCssProvider *provider = gtk_css_provider_new();
    GError *error = NULL;
    gtk_css_provider_load_from_path(provider, CSS_PATH, &error);
    if (error) {
        fprintf(stderr, "picker: CSS error: %s\n", error->message);
        g_clear_error(&error);
    }
    GdkScreen *screen = gdk_screen_get_default();
    if (screen) {
        gtk_style_context_add_provider_for_screen(
            screen, GTK_STYLE_PROVIDER(provider),
            GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    }
    g_object_unref(provider);
    state->css_loaded = TRUE;
}

static void compute_column_widths(AppState *state) {
    int max_title = 4;
    gboolean has_meta = FALSE;
    int max_detail_label = 0;
    for (guint i = 0; i < state->items->len; i++) {
        PickerItem *item = g_ptr_array_index(state->items, i);
        int title_len = (int)g_utf8_strlen(item->title ? item->title : "", -1);
        if (title_len > max_title) {
            max_title = title_len;
        }
        if (item->meta && *item->meta) {
            has_meta = TRUE;
        }
        for (guint j = 0; j < item->details->len; j++) {
            PickerDetail *detail = g_ptr_array_index(item->details, j);
            int len = (int)g_utf8_strlen(detail->label ? detail->label : "", -1);
            if (len > max_detail_label) {
                max_detail_label = len;
            }
        }
    }
    state->title_width = 0;
    if (has_meta) {
        state->title_width = 16;
    }
    state->detail_label_width = max_detail_label;
}

static void activate_app(AppState *state) {
    if (!state->items) {
        if (loader_state.thread) {
            g_thread_join(loader_state.thread);
            loader_state.thread = NULL;
        }
        state->items = loader_state.items;
        loader_state.items = NULL;
        if (!state->items) {
            state->items = g_ptr_array_new_with_free_func(picker_item_free);
        }
        compute_column_widths(state);
    }
    load_css(state);
    state->date_group = gtk_size_group_new(GTK_SIZE_GROUP_HORIZONTAL);
    state->window_group = gtk_size_group_new(GTK_SIZE_GROUP_HORIZONTAL);
    state->status_group = gtk_size_group_new(GTK_SIZE_GROUP_HORIZONTAL);

    GtkWidget *window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    state->window = window;
    gtk_window_set_title(GTK_WINDOW(window), state->provider->title);
    gtk_window_set_decorated(GTK_WINDOW(window), FALSE);
    g_signal_connect(window, "delete-event", G_CALLBACK(on_delete_event), state);
    GdkScreen *screen = gtk_widget_get_screen(window);
    GdkVisual *visual = gdk_screen_get_rgba_visual(screen);
    if (visual && gdk_screen_is_composited(screen)) {
        gtk_widget_set_visual(window, visual);
    }
    gtk_widget_set_app_paintable(window, TRUE);

    GtkWidget *overlay = gtk_overlay_new();
    gtk_widget_set_hexpand(overlay, TRUE);
    gtk_widget_set_vexpand(overlay, TRUE);

    GtkWidget *backdrop = gtk_event_box_new();
    gtk_widget_set_hexpand(backdrop, TRUE);
    gtk_widget_set_vexpand(backdrop, TRUE);
    gtk_style_context_add_class(gtk_widget_get_style_context(backdrop), "backdrop");
    gtk_widget_add_events(backdrop, GDK_BUTTON_PRESS_MASK);
    g_signal_connect(backdrop, "button-press-event",
                     G_CALLBACK(on_backdrop_pressed), state);
    gtk_container_add(GTK_CONTAINER(overlay), backdrop);

    GtkWidget *picker = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_style_context_add_class(gtk_widget_get_style_context(picker), "picker");
    gtk_widget_set_size_request(picker, state->provider->width,
                                state->provider->height);
    gtk_widget_set_halign(picker, GTK_ALIGN_CENTER);
    gtk_widget_set_valign(picker, GTK_ALIGN_CENTER);
    gtk_overlay_add_overlay(GTK_OVERLAY(overlay), picker);
    gtk_container_add(GTK_CONTAINER(window), overlay);

    GtkWidget *search_header = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 12);
    gtk_style_context_add_class(gtk_widget_get_style_context(search_header),
                                "search-header");
    gtk_box_pack_start(GTK_BOX(picker), search_header, FALSE, TRUE, 0);
    state->search_header = search_header;

    GtkWidget *search_overlay = gtk_overlay_new();
    gtk_widget_set_hexpand(search_overlay, TRUE);
    GtkWidget *search = gtk_entry_new();
    gtk_widget_set_hexpand(search, TRUE);
    g_signal_connect(search, "changed", G_CALLBACK(on_search_changed), state);
    g_signal_connect(search, "focus-in-event", G_CALLBACK(on_search_focus_in),
                     state);
    g_signal_connect(search, "focus-out-event", G_CALLBACK(on_search_focus_out),
                     state);
    gtk_container_add(GTK_CONTAINER(search_overlay), search);

    GtkWidget *search_icon = gtk_drawing_area_new();
    gtk_widget_set_size_request(search_icon, 16, 16);
    gtk_widget_set_halign(search_icon, GTK_ALIGN_START);
    gtk_widget_set_valign(search_icon, GTK_ALIGN_CENTER);
    gtk_widget_set_margin_start(search_icon, 9);
    g_signal_connect(search_icon, "draw", G_CALLBACK(draw_search_icon), NULL);
    gtk_overlay_add_overlay(GTK_OVERLAY(search_overlay), search_icon);
    gtk_overlay_set_overlay_pass_through(GTK_OVERLAY(search_overlay), search_icon,
                                         TRUE);

    GtkWidget *search_placeholder = gtk_label_new(state->provider->placeholder);
    gtk_style_context_add_class(
        gtk_widget_get_style_context(search_placeholder), "search-placeholder");
    gtk_widget_set_halign(search_placeholder, GTK_ALIGN_START);
    gtk_widget_set_valign(search_placeholder, GTK_ALIGN_CENTER);
    gtk_widget_set_margin_start(search_placeholder, 30);
    gtk_overlay_add_overlay(GTK_OVERLAY(search_overlay), search_placeholder);
    gtk_overlay_set_overlay_pass_through(GTK_OVERLAY(search_overlay),
                                         search_placeholder, TRUE);

    gtk_box_pack_start(GTK_BOX(search_header), search_overlay, TRUE, TRUE, 0);
    GtkWidget *mode_badge = gtk_label_new(
        state->provider->badge ? state->provider->badge : "Apps");
    gtk_style_context_add_class(gtk_widget_get_style_context(mode_badge),
                                "mode-badge");
    gtk_widget_set_valign(mode_badge, GTK_ALIGN_CENTER);
    gtk_box_pack_end(GTK_BOX(search_header), mode_badge, FALSE, FALSE, 0);
    state->search = search;
    state->search_placeholder = search_placeholder;

    GtkWidget *scroll = gtk_scrolled_window_new(NULL, NULL);
    gtk_widget_set_vexpand(scroll, TRUE);
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroll),
                                   GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC);
    GtkWidget *listbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_style_context_add_class(gtk_widget_get_style_context(listbox),
                                "picker-list");
    gtk_widget_set_valign(listbox, GTK_ALIGN_START);
    gtk_container_add(GTK_CONTAINER(scroll), listbox);
    gtk_box_pack_start(GTK_BOX(picker), scroll, TRUE, TRUE, 0);
    state->scroll = scroll;
    state->listbox = listbox;

    GtkWidget *footer = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_style_context_add_class(gtk_widget_get_style_context(footer), "footer");
    GtkWidget *hints = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 14);
    gtk_style_context_add_class(gtk_widget_get_style_context(hints),
                                "footer-hints");
    add_footer_hint(hints, "↑↓", "Navigate");
    add_footer_hint(hints, "→", "Expand");
    add_footer_hint(hints, "↵", "Open");
    gtk_box_pack_start(GTK_BOX(footer), hints, FALSE, FALSE, 0);
    GtkWidget *close_hint = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_style_context_add_class(gtk_widget_get_style_context(close_hint),
                                "footer-hint");
    GtkWidget *esc_kbd = gtk_label_new("Esc");
    gtk_style_context_add_class(gtk_widget_get_style_context(esc_kbd), "kbd");
    gtk_box_pack_start(GTK_BOX(close_hint), esc_kbd, FALSE, FALSE, 0);
    GtkWidget *esc_text = gtk_label_new("Close");
    gtk_style_context_add_class(gtk_widget_get_style_context(esc_text),
                                "footer-text");
    gtk_widget_set_margin_start(esc_text, 5);
    gtk_box_pack_start(GTK_BOX(close_hint), esc_text, FALSE, FALSE, 0);
    gtk_box_pack_end(GTK_BOX(footer), close_hint, FALSE, FALSE, 0);
    gtk_box_pack_start(GTK_BOX(picker), footer, FALSE, TRUE, 0);

    guint initial_rows = state->items->len;
    for (guint i = 0; i < initial_rows; i++) {
        PickerItem *item = g_ptr_array_index(state->items, i);
        RowData *row = build_row(state, item);
        g_ptr_array_add(state->rows, row);
        gtk_container_add(GTK_CONTAINER(listbox), row->row);
    }
    rebuild_targets(state);
    if (state->rows->len > 0) {
        RowData *first = g_ptr_array_index(state->rows, 0);
        set_current_target(state, first, NULL, NULL);
    }

    GtkEventController *keys = gtk_event_controller_key_new(window);
    gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE);
    g_signal_connect(keys, "key-pressed", G_CALLBACK(on_key_pressed), state);

    gtk_layer_init_for_window(GTK_WINDOW(window));
    char *namespace = g_strdup_printf("picker-%s", state->provider->name);
    gtk_layer_set_namespace(GTK_WINDOW(window), namespace);
    g_free(namespace);
    gtk_layer_set_layer(GTK_WINDOW(window), GTK_LAYER_SHELL_LAYER_OVERLAY);
    gtk_layer_set_keyboard_mode(GTK_WINDOW(window),
                                GTK_LAYER_SHELL_KEYBOARD_MODE_EXCLUSIVE);
    gtk_layer_set_exclusive_zone(GTK_WINDOW(window), 0);
    gtk_layer_set_anchor(GTK_WINDOW(window), GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
    gtk_layer_set_anchor(GTK_WINDOW(window), GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
    gtk_layer_set_anchor(GTK_WINDOW(window), GTK_LAYER_SHELL_EDGE_TOP, TRUE);
    gtk_layer_set_anchor(GTK_WINDOW(window), GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);

    g_signal_connect_after(window, "draw", G_CALLBACK(picker_first_draw_after),
                           state);
    gtk_widget_show_all(window);
    gtk_window_present(GTK_WINDOW(window));
    gtk_widget_grab_focus(search);
    ensure_target_visible(state);
}

static void print_items(GPtrArray *items) {
    for (guint i = 0; i < items->len; i++) {
        PickerItem *item = g_ptr_array_index(items, i);
        printf("%s", item->title ? item->title : "");
        if (item->meta && *item->meta) {
            printf(" | %s", item->meta);
        }
        printf("\n");
        for (guint j = 0; j < item->details->len; j++) {
            PickerDetail *detail = g_ptr_array_index(item->details, j);
            char *text = detail->text;
            char *loaded = NULL;
            if (!text && detail->loader) {
                loaded = detail->loader(detail->data);
                text = loaded;
            }
            if (text && *text) {
                char *one_line = clean_text(text, -1, FALSE);
                printf("  %s: %s\n", detail->label, one_line);
                g_free(one_line);
            }
            g_free(loaded);
        }
        for (guint j = 0; j < item->actions->len; j++) {
            PickerAction *action = g_ptr_array_index(item->actions, j);
            printf("  Action: %s\n", action->label);
        }
    }
}

static void parse_args(int argc, char **argv, const char **provider,
                       const char **sort, gboolean *list) {
    *provider = NULL;
    *sort = NULL;
    *list = FALSE;
    for (int i = 1; i < argc; i++) {
        const char *arg = argv[i];
        if (strcmp(arg, "--list") == 0) {
            *list = TRUE;
        } else if (strcmp(arg, "--provider") == 0 && i + 1 < argc) {
            *provider = argv[++i];
        } else if (g_str_has_prefix(arg, "--provider=")) {
            *provider = arg + strlen("--provider=");
        } else if (strcmp(arg, "--sort") == 0 && i + 1 < argc) {
            *sort = argv[++i];
        } else if (g_str_has_prefix(arg, "--sort=")) {
            *sort = arg + strlen("--sort=");
        }
    }
}

static int acquire_instance_lock(const char *provider_name) {
    const char *runtime_dir = g_getenv("XDG_RUNTIME_DIR");
    if (!runtime_dir || !*runtime_dir) {
        runtime_dir = g_get_tmp_dir();
    }

    char *lock_name = g_strdup_printf("picker-%s.lock", provider_name);
    char *lock_path = g_build_filename(runtime_dir, lock_name, NULL);
    g_free(lock_name);

    int fd = open(lock_path, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    if (fd < 0) {
        g_printerr("picker: cannot open lock file %s: %s\n", lock_path,
                   g_strerror(errno));
        g_free(lock_path);
        return -1;
    }
    g_free(lock_path);

    if (flock(fd, LOCK_EX | LOCK_NB) < 0) {
        if (errno == EWOULDBLOCK || errno == EAGAIN) {
            close(fd);
            return -2;
        }
        g_printerr("picker: cannot lock instance: %s\n", g_strerror(errno));
        close(fd);
        return -1;
    }

    return fd;
}

int main(int argc, char **argv) {
    setlocale(LC_ALL, "");
    const char *provider_name = NULL;
    const char *sort = NULL;
    gboolean list_only = FALSE;
    parse_args(argc, argv, &provider_name, &sort, &list_only);
    if (!provider_name) {
        fprintf(stderr, "picker: the following arguments are required: --provider\n");
        return 2;
    }
    if (sort && strcmp(sort, "recent") != 0 && strcmp(sort, "created") != 0 &&
        strcmp(sort, "name") != 0) {
        fprintf(stderr, "picker: invalid --sort value: %s\n", sort);
        return 2;
    }
    PickerProvider *provider = find_provider(provider_name);
    if (!provider) {
        fprintf(stderr, "picker: Unknown picker provider: %s\n", provider_name);
        return 2;
    }

    if (list_only) {
        GPtrArray *items = provider->load_items(sort);
        print_items(items);
        g_ptr_array_unref(items);
        return 0;
    }

    int lock_fd = acquire_instance_lock(provider->name);
    if (lock_fd == -2) {
        return 0;
    }

    AppState state = {0};
    state.provider = provider;
    state.rows = g_ptr_array_new_with_free_func(row_data_free);
    state.targets = g_ptr_array_new_with_free_func(target_free);

    loader_state.provider = provider;
    loader_state.sort = sort;
    loader_state.items = NULL;
    loader_state.thread = g_thread_new("picker-loader", loader_thread_fn, &loader_state);

    int gtk_argc = 1;
    char *gtk_argv_storage[] = {argv[0], NULL};
    char **gtk_argv = gtk_argv_storage;
    gtk_init(&gtk_argc, &gtk_argv);
    activate_app(&state);
    gtk_main();
    if (loader_state.thread) {
        g_thread_join(loader_state.thread);
        loader_state.thread = NULL;
    }
    if (loader_state.items) {
        g_ptr_array_unref(loader_state.items);
        loader_state.items = NULL;
    }
    g_ptr_array_unref(state.rows);
    g_ptr_array_unref(state.targets);
    if (state.items) {
        g_ptr_array_unref(state.items);
    }
    if (lock_fd >= 0) {
        close(lock_fd);
    }
    return 0;
}
