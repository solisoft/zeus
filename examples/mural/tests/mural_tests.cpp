#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickItem>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QTemporaryDir>
#include <QtTest>

#include "backend.h"
#include "painter.h"
#include "places.h"
#include "theme.h"
#include "translator.h"

namespace {

bool write(const QString &path, const QByteArray &contents) {
    QFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(contents) == contents.size();
}

// A folder of places, each in one color.
bool places(const QString &folder, const QStringList &names, QSize size = QSize(160, 90)) {
    bool good = QDir().mkpath(folder);
    for (int i = 0; i < names.size(); ++i) {
        QImage image(size, QImage::Format_RGB32);
        image.fill(QColor::fromHsv(i * 60, 255, 255));
        good = image.save(folder + '/' + names[i]) && good;
    }
    return good;
}

int lines(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll().count('\n') : 0;
}

// The window's item with this objectName. What a Repeater, ListView or Loader
// makes isn't a QObject child of the window, so findChild never finds it; walk
// the items instead. Popups aren't items: find those with findChild.
QQuickItem *item(QQuickItem *from, const QString &name) {
    for (auto *child : from->childItems()) {
        if (child->objectName() == name)
            return child;
        if (auto *found = item(child, name))
            return found;
    }
    return nullptr;
}

// A hyprctl that answers with response.json beside it and counts its calls.
QString fakeHyprctl(const QString &directory) {
    const QString command = directory + "/hyprctl";
    write(command, "#!/bin/bash\necho >> '" + directory.toUtf8() + "/calls'\ncat '" + directory.toUtf8()
                       + "/response.json'\n");
    QFile::setPermissions(command, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
    return command;
}

QJsonObject readCatalog(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()).object() : QJsonObject();
}

// The placeholders in a text, sorted: %1 to %99, and the count (%n, %Ln).
QStringList placeholders(const QString &text) {
    static const QRegularExpression placeholder("%L?(?:[1-9][0-9]?|n)");
    QStringList found;
    for (auto it = placeholder.globalMatch(text); it.hasNext();)
        found << it.next().captured();
    found.sort();
    return found;
}

// Every text the sources hand to qsTr() or tr(), and whether a call passes it
// a count. It walks the code a token at a time, so a string never hides a
// comment or the other way round, C++'s adjacent literals join, and QML's
// single quotes count. A text that isn't a literal can't be in a catalog.
QMap<QString, bool> translatables(const QString &folder, QStringList *problems) {
    QMap<QString, bool> found;
    for (const QFileInfo &info : QDir(folder).entryInfoList({"*.qml", "*.js", "*.cpp", "*.h"}, QDir::Files)) {
        QFile file(info.filePath());
        if (!file.open(QIODevice::ReadOnly))
            continue;
        const QString code = QString::fromUtf8(file.readAll());
        qsizetype i = 0;
        auto literal = [&](QString *text) {
            const QChar quote = code[i++];
            for (; i < code.size() && code[i] != quote; ++i) {
                if (code[i] == '\\' && i + 1 < code.size()) {
                    const QChar escaped = code[++i];
                    const int digits = escaped == 'u' ? 4 : escaped == 'x' ? 2 : 0;
                    bool hex = false;
                    const ushort unit = code.mid(i + 1, digits).toUShort(&hex, 16);
                    if (digits && hex) {
                        *text += QChar(unit);
                        i += digits;
                    } else {
                        *text += escaped == 'n' ? QChar('\n') : escaped == 't' ? QChar('\t') : escaped;
                    }
                } else {
                    *text += code[i];
                }
            }
            ++i;
        };
        auto skipSpace = [&] {
            while (i < code.size() && code[i].isSpace())
                ++i;
        };
        while (i < code.size()) {
            const QChar c = code[i];
            if (code.mid(i, 2) == "//") {
                i = code.indexOf('\n', i);
                if (i < 0)
                    break;
            } else if (code.mid(i, 2) == "/*") {
                i = code.indexOf("*/", i + 2);
                if (i < 0)
                    break;
                i += 2;
            } else if (c == '"' || c == '\'') {
                QString skipped;
                literal(&skipped);
            } else if (c.isLetter() || c == '_') {
                const qsizetype start = i;
                while (i < code.size() && (code[i].isLetterOrNumber() || code[i] == '_'))
                    ++i;
                const QString word = code.mid(start, i - start);
                skipSpace();
                if ((word != "qsTr" && word != "tr") || i >= code.size() || code[i] != '(')
                    continue;
                ++i;
                skipSpace();
                if (i >= code.size() || (code[i] != '"' && code[i] != '\'')) {
                    *problems << info.fileName() + ": not a literal: " + code.mid(start, 40);
                    continue;
                }
                QString text;
                do {
                    literal(&text);
                    skipSpace();
                } while (i < code.size() && code[i] == '"');
                // The arguments after the text, to the call's closing parenthesis.
                int depth = 0, commas = 0;
                while (i < code.size()) {
                    const QChar d = code[i];
                    if (d == '"' || d == '\'') {
                        QString skipped;
                        literal(&skipped);
                        continue;
                    }
                    if (d == '(' || d == '[' || d == '{')
                        ++depth;
                    else if ((d == ')' || d == ']' || d == '}') && depth-- == 0)
                        break;
                    else if (d == ',' && depth == 0)
                        ++commas;
                    ++i;
                }
                found[text] = found.value(text) || commas >= 2;
            } else {
                ++i;
            }
        }
    }
    return found;
}

} // namespace

class MuralTests : public QObject {
    Q_OBJECT

private slots:
    void initTestCase() { QQuickStyle::setStyle("Material"); }

    void everyStyleFillsThePicture() {
        const QList<qint32> theme = Painter::inks(Theme::readThemeColors({}).colors);
        for (int style = 0; style < Painter::styles().size(); ++style) {
            const Order order{style, 7, QSize(64, 36), theme};
            const Painted done = Painter::paint(order);
            QVERIFY2(done.error.isEmpty(), qPrintable(done.error));
            QCOMPARE(done.image.size(), QSize(64, 36));
            QSet<QRgb> colors;
            for (int y = 0; y < 36; ++y)
                for (int x = 0; x < 64; ++x)
                    colors << done.image.pixel(x, y);
            QVERIFY2(colors.size() > 20, qPrintable(Painter::styles()[style]));
            QVERIFY(Painter::paint(order).image == done.image);
        }
        // The library refuses what it does not know, with a reason.
        const Painted wrong = Painter::paint({99, 7, QSize(8, 8), theme});
        QVERIFY(wrong.image.isNull());
        QVERIFY2(wrong.error.contains("the style"), qPrintable(wrong.error));
    }

    void goesBackAndForward() {
        QTemporaryDir dir;
        Theme theme(dir.path());
        Backend backend(&theme, {}, QSize(64, 36));
        const int first = backend.number();
        QVERIFY(!backend.canGoBack());
        backend.back();
        QCOMPARE(backend.number(), first);

        backend.setStyle(3);
        QCOMPARE(backend.style(), 3);
        QCOMPARE(backend.number(), first);
        backend.setStyle(3);
        backend.setStyle(99);
        backend.back();
        QCOMPARE(backend.style(), 1);
        QVERIFY(!backend.canGoBack());
        backend.forward();
        QCOMPARE(backend.style(), 3);
        // After the last one, there is a new one.
        backend.forward();
        QCOMPARE(backend.style(), 3);
        backend.back();
        backend.back();
        QVERIFY(!backend.canGoBack());
    }

    void followsTheTheme() {
        QTemporaryDir dir;
        QVERIFY(QDir(dir.path()).mkpath("theme"));
        Theme theme(dir.path());
        Backend backend(&theme, {}, QSize(64, 36));
        QSignalSpy painted(&backend, &Backend::painted);
        backend.showAt(64, 36);
        QTRY_COMPARE(painted.size(), 1);
        const QImage before = backend.image();
        QVERIFY(write(dir.path() + "/theme/colors.toml", "background = \"#faf4ed\"\naccent = \"#56949f\"\n"));
        QTRY_COMPARE(painted.size(), 2);
        QVERIFY(backend.image() != before);
    }

    void savesAPictureOfTheScreen() {
        QTemporaryDir dir;
        Theme theme(dir.path());
        Backend backend(&theme, {dir.path() + "/pictures", {}, {}, {}}, QSize(128, 72));
        backend.save();
        QVERIFY(backend.saving());
        QTRY_VERIFY(!backend.saving());
        const QString file = QStringLiteral("%1/pictures/mural-ridges-%2.png").arg(dir.path()).arg(backend.number());
        QCOMPARE(QImage(file).size(), QSize(128, 72));
        QVERIFY2(backend.message().contains(file), qPrintable(backend.message()));

        // A place that can't be written is said, and leaves nothing.
        QVERIFY(write(dir.path() + "/file", "x"));
        Backend refused(&theme, {dir.path() + "/file/pictures", {}, {}, {}}, QSize(128, 72));
        refused.save();
        QTRY_VERIFY(refused.message().startsWith("That didn't work"));
    }

    void setsTheWallpaperOfTheTheme() {
        QTemporaryDir dir;
        Theme theme(dir.path());
        const QString command = dir.path() + "/set";
        QVERIFY(write(command, "#!/bin/bash\necho \"$1\" > '" + dir.path().toUtf8() + "/asked'\n"));
        QVERIFY(QFile::setPermissions(command, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner));
        QVERIFY(write(dir.path() + "/theme.name", "tokyo-night\n"));
        const Backend::Places places{dir.path() + "/pictures", dir.path() + "/backgrounds", dir.path() + "/theme.name",
                                     command};
        Backend backend(&theme, places, QSize(128, 72));
        backend.setAsWallpaper();
        QTRY_COMPARE(backend.message(), QString("This is your wallpaper now"));
        QFile asked(dir.path() + "/asked");
        QVERIFY(asked.open(QIODevice::ReadOnly));
        const QString file = QString::fromUtf8(asked.readAll()).trimmed();
        QCOMPARE(file, QStringLiteral("%1/backgrounds/tokyo-night/mural-ridges-%2.png").arg(dir.path()).arg(backend.number()));
        QCOMPARE(QImage(file).size(), QSize(128, 72));

        // Without Omarchy, the picture is kept and the window says where.
        Backend alone(&theme, {dir.path() + "/pictures", {}, {}, {}}, QSize(128, 72));
        alone.setAsWallpaper();
        QTRY_VERIFY(alone.message().startsWith("Omarchy isn't here"));
        QCOMPARE(QDir(dir.path() + "/pictures").entryList(QDir::Files).size(), 1);
    }

    void readsThePlaces() {
        QTemporaryDir dir;
        QVERIFY(places(dir.path(), {"hong-kong-day.png", "kyoto-day.png", "kyoto-evening.png", "my-street.png"}));
        QVERIFY(write(dir.path() + "/notes.txt", "x"));
        const QList<Place> found = PlaceFolder::read(dir.path());
        QCOMPARE(found.size(), 4);
        QCOMPARE(found[0].name, QString("Hong Kong"));
        QCOMPARE(found[0].time, QString("day"));
        QCOMPARE(found[3].name, QString("My Street"));
        QCOMPARE(found[3].time, QString());
        QVERIFY(PlaceFolder::read({}).isEmpty());
        QVERIFY(PlaceFolder::read(dir.path() + "/none").isEmpty());

        // The place of the theme first, else one in the light of the theme.
        QCOMPARE(PlaceFolder::first(found, "kyoto", false), 2);
        QCOMPARE(PlaceFolder::first(found, "kyoto", true), 1);
        QCOMPARE(PlaceFolder::first(found, "gruvbox", false), 2);
        QCOMPARE(PlaceFolder::first(found, "", true), 0);
    }

    void opensAPlaceInTheShapeOfTheScreen() {
        // Three bands, of which a taller screen only keeps the middle one.
        QTemporaryDir dir;
        QImage bands(300, 100, QImage::Format_RGB32);
        for (int x = 0; x < 300; ++x)
            for (int y = 0; y < 100; ++y)
                bands.setPixelColor(x, y, x < 100 ? Qt::red : x < 200 ? Qt::green : Qt::blue);
        const QString file = dir.path() + "/bands.png";
        QVERIFY(bands.save(file));
        const Painted done = PlaceFolder::open(file, QSize(50, 50));
        QVERIFY2(done.error.isEmpty(), qPrintable(done.error));
        QCOMPARE(done.image.size(), QSize(50, 50));
        for (int x : {3, 25, 46})
            QCOMPARE(done.image.pixelColor(x, 25), QColor(Qt::green));
        // A larger screen than the picture is filled too.
        QCOMPARE(PlaceFolder::open(file, QSize(640, 360)).image.size(), QSize(640, 360));

        QVERIFY(write(dir.path() + "/broken.png", "not a picture"));
        QVERIFY(PlaceFolder::open(dir.path() + "/broken.png", QSize(50, 50)).error.contains("broken.png"));
    }

    void walksThroughThePlaces() {
        QTemporaryDir dir;
        QVERIFY(places(dir.path() + "/places", {"kyoto-day.png", "kyoto-evening.png", "paris-night.png"}));
        QVERIFY(write(dir.path() + "/theme.name", "kyoto\n"));
        QVERIFY(QDir(dir.path()).mkpath("theme"));
        Theme theme(dir.path());
        Backend backend(&theme, {dir.path() + "/pictures", {}, dir.path() + "/theme.name", {}, dir.path() + "/places"},
                        QSize(128, 72));
        QSignalSpy painted(&backend, &Backend::painted);
        QVERIFY(backend.hasPlaces());
        QCOMPARE(backend.place(), QString());
        backend.setStyle(5);
        QCOMPARE(backend.place(), QString("Kyoto, in the evening"));
        backend.showAt(64, 36);
        QTRY_COMPARE(painted.size(), 1);
        QCOMPARE(backend.image().size(), QSize(64, 36));
        backend.another();
        QCOMPARE(backend.place(), QString("Paris, at night"));
        // After the last one comes the first.
        backend.another();
        QCOMPARE(backend.place(), QString("Kyoto, by day"));
        backend.back();
        QCOMPARE(backend.place(), QString("Paris, at night"));
        QTRY_COMPARE(backend.image().pixelColor(30, 18), QColor(Qt::green));

        // A place keeps its colors when the theme changes.
        QSignalSpy changed(&theme, &Theme::changed);
        const QString shown = backend.source();
        QVERIFY(write(dir.path() + "/theme/colors.toml", "background = \"#faf4ed\"\n"));
        QTRY_VERIFY(!changed.isEmpty());
        QTest::qWait(100);
        QCOMPARE(backend.source(), shown);

        backend.save();
        QTRY_VERIFY(!backend.saving());
        QCOMPARE(QImage(dir.path() + "/pictures/mural-paris-night.png").size(), QSize(128, 72));

        backend.setStyle(0);
        QCOMPARE(backend.style(), 0);
        QCOMPARE(backend.place(), QString());

        // Without a folder there are only the styles of Zeus.
        Backend none(&theme, {dir.path() + "/pictures", {}, {}, {}}, QSize(128, 72));
        QVERIFY(!none.hasPlaces());
        none.setStyle(5);
        QCOMPARE(none.style(), 1);
    }

    void themeFallsBack() {
        QTemporaryDir dir;
        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QColor("#FFD60A"));
        QCOMPARE(theme.accentForeground(), QColor("black"));
        QVERIFY(!theme.light());
        QCOMPARE(theme.radius(), 0);
    }

    void themeReadsThePalette() {
        QTemporaryDir dir;
        QVERIFY(QDir(dir.path()).mkpath("theme"));
        QVERIFY(write(dir.path() + "/theme/colors.toml", "mode = \"light\"\n"
                                                         "theme_type = \"dark\"\n"
                                                         "accent = \"#112233\"\n"
                                                         "bg = #fafafa # paper\n"
                                                         "foreground = '#202020'\n"
                                                         "color1 = \"#aa0000\"\n"));

        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QColor("#112233"));
        QCOMPARE(theme.accentForeground(), QColor("white"));
        QCOMPARE(theme.background(), QColor("#fafafa"));
        QCOMPARE(theme.foreground(), QColor("#202020"));
        QCOMPARE(theme.colors().value("red").value<QColor>(), QColor("#aa0000"));
        QVERIFY(theme.light());
    }

    void themeAsksHyprlandAgainOnlyWhenItReloads() {
        // The fake Hyprland lives outside the theme directory, whose changes
        // the Theme also follows.
        QTemporaryDir dir, hypr;
        const QString command = fakeHyprctl(hypr.path());
        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":4}"));
        QLocalServer events;
        QVERIFY(events.listen(hypr.filePath("events.sock")));

        // Once on start, and once more when the event socket connects.
        Theme theme(dir.path(), nullptr, command, events.fullServerName());
        QTRY_VERIFY(events.hasPendingConnections());
        QLocalSocket *hyprland = events.nextPendingConnection();
        QTRY_COMPARE(lines(hypr.filePath("calls")), 2);
        QTRY_COMPARE(theme.radius(), 4);

        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":10}"));
        QTest::qWait(300);
        QCOMPARE(lines(hypr.filePath("calls")), 2);
        // Events arrive in pieces; only a whole configreloaded line counts.
        hyprland->write("activewindow>>kitty,~\nconfigrel");
        hyprland->flush();
        QTest::qWait(100);
        QCOMPARE(lines(hypr.filePath("calls")), 2);
        hyprland->write("oaded>>\n");
        QTRY_COMPARE(theme.radius(), 10);
        QCOMPARE(lines(hypr.filePath("calls")), 3);
    }

    void themeReachesHyprlandOnceItListens() {
        QTemporaryDir dir, hypr;
        const QString command = fakeHyprctl(hypr.path());
        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":4}"));
        Theme theme(dir.path(), nullptr, command, hypr.filePath("events.sock"));
        QTRY_COMPARE(theme.radius(), 4);

        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":8}"));
        QLocalServer events;
        QVERIFY(events.listen(hypr.filePath("events.sock")));
        QTRY_VERIFY_WITH_TIMEOUT(events.hasPendingConnections(), 5000);
        QTRY_COMPARE(theme.radius(), 8);
    }

    void translatorFallsBackToEnglish() {
        QTemporaryDir dir;
        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("en"));
        QVERIFY(translator.translate("Main", "Save").isNull());
    }

    void translatorFollowsTheLanguageFile() {
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/language", "pt-BR\n"));
        QVERIFY(write(dir.path() + "/pt.json", R"({"Save": "Guardar", "Open": "Abrir"})"));
        QVERIFY(write(dir.path() + "/pt-BR.json", R"({"Save": "Salvar"})"));

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("pt-BR"));
        QCOMPARE(translator.translate("Main", "Save"), QString("Salvar"));
        QCOMPARE(translator.translate("Main", "Open"), QString("Abrir"));
        QVERIFY(translator.translate("Main", "Quit").isNull());
    }

    void translatorSeesAFirstPick() {
        // Before the first pick there is no ~/.config/omarchy to watch.
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/da.json", R"({"Save": "Gem"})"));
        Translator translator(dir.path() + "/omarchy/language", dir.path());
        QVERIFY(QDir(dir.path()).mkpath("omarchy"));
        QVERIFY(write(dir.path() + "/omarchy/language", "da\n"));
        QTRY_COMPARE(translator.translate("Main", "Save"), QString("Gem"));
    }

    void translatorPicksPluralForms() {
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/language", "ru\n"));
        QVERIFY(write(dir.path() + "/en.json", R"({"%n clips": {"one": "%n clip", "other": "%n clips"},
                                                   "%n files": {"one": "%n file", "other": "%n files"}})"));
        QVERIFY(write(dir.path() + "/ru.json", R"({"%n clips": {"one": "%n клип", "few": "%n клипа", "many": "%n клипов", "other": "%n клипа"}})"));

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 21), QString("%n клип"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 22), QString("%n клипа"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 25), QString("%n клипов"));
        // An untranslated counted string falls back to English, with English rules.
        QCOMPARE(translator.translate("Main", "%n files", nullptr, 21), QString("%n files"));
    }

    void englishCatalogListsEveryString() {
        // en.json is what translators work from: every text the sources
        // translate is in it, as itself or, when counted, as its English
        // plural forms, and nothing else is.
        const QString sources = QFileInfo(QFINDTESTDATA("../src/Main.qml")).absolutePath();
        QStringList problems;
        const QMap<QString, bool> used = translatables(sources, &problems);
        const QJsonObject english = readCatalog(sources + "/i18n/en.json");
        for (auto it = used.begin(); it != used.end(); ++it) {
            const QJsonValue value = english.value(it.key());
            if (value.isUndefined())
                problems << "missing from en.json: " + it.key();
            else if (it.value() && (value.toObject().keys() != QStringList{"one", "other"}
                                    || value.toObject().value("other").toString() != it.key()))
                problems << "counted, so needs its one and other forms: " + it.key();
            else if (!it.value() && value.toString() != it.key())
                problems << "should be itself: " + it.key();
        }
        for (const QString &key : english.keys())
            if (!used.contains(key))
                problems << "in en.json but no source translates it: " + key;
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join('\n')));
    }

    void catalogsMatchTheEnglishOne() {
        // A catalog may lack a string (it shows in English meanwhile), but what
        // it has translates something in en.json, with the same placeholders,
        // and a counted string has every form its language uses.
        const QString folder = QFileInfo(QFINDTESTDATA("../src/i18n/en.json")).absolutePath();
        const QJsonObject english = readCatalog(folder + "/en.json");
        QStringList problems;
        for (const QFileInfo &file : QDir(folder).entryInfoList({"*.json"}, QDir::Files)) {
            const QString code = file.completeBaseName();
            const QJsonObject catalog = readCatalog(file.filePath());
            if (catalog.isEmpty())
                problems << code + ": not a JSON object, or empty";
            // Some languages reach a form only at a million ("many" in French).
            QSet<QString> categories{"other", Translator::pluralCategory(code, 1000000)};
            for (long long n = 0; n <= 1000; ++n)
                categories << Translator::pluralCategory(code, n);
            for (auto it = catalog.begin(); it != catalog.end(); ++it) {
                const QString where = code + ": " + it.key() + ": ";
                const QJsonValue source = english.value(it.key());
                if (source.isUndefined()) {
                    problems << where + "not in en.json";
                } else if (source.isString()) {
                    if (!it.value().isString() || it.value().toString().isEmpty())
                        problems << where + "needs a translation";
                    else if (placeholders(it.value().toString()) != placeholders(it.key()))
                        problems << where + "has other placeholders than the English";
                } else {
                    const QJsonObject forms = it.value().toObject();
                    const QStringList wanted = placeholders(source.toObject().value("other").toString());
                    for (const QString &category : categories)
                        if (forms.value(category).toString().isEmpty())
                            problems << where + "needs its " + category + " form";
                    // A form other than "other" may say its number in words.
                    for (auto form = forms.begin(); form != forms.end(); ++form) {
                        const QStringList has = placeholders(form.value().toString());
                        QStringList needed = wanted;
                        if (form.key() != "other")
                            needed.removeIf([&](const QString &p) { return p.endsWith('n') && !has.contains(p); });
                        if (has != needed)
                            problems << where + form.key() + " has other placeholders than the English";
                    }
                }
            }
        }
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join('\n')));
    }

    void windowLoadsAndAnswersTheKeyboard() {
        // A temp language and theme, so the test never depends on the desktop's.
        QTemporaryDir dir;
        Translator translator(dir.path() + "/language");
        QCoreApplication::installTranslator(&translator);
        Theme theme(dir.path());
        QVERIFY(places(dir.path() + "/places", {"kyoto-evening.png"}));
        Backend backend(&theme, {dir.path() + "/pictures", {}, {}, {}, dir.path() + "/places"}, QSize(320, 180));

        QQmlApplicationEngine engine;
        engine.addImageProvider("mural", new PictureProvider(&backend));
        QStringList warnings;
        connect(&engine, &QQmlEngine::warnings, this, [&](const QList<QQmlError> &errors) {
            for (const auto &error : errors)
                warnings << error.toString();
        });
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.load(QUrl("qrc:/Main.qml"));
        QVERIFY(!engine.rootObjects().isEmpty());
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));

        // The picture has the shape of the screen, whatever that of the window.
        auto *picture = item(window->contentItem(), "picture");
        QVERIFY(picture);
        QTRY_VERIFY(!backend.source().isEmpty());
        QVERIFY(qAbs(picture->width() / picture->height() - 16.0 / 9) < 0.01);
        QCOMPARE(backend.image().size(), (picture->size() * window->devicePixelRatio()).toSize());

        const int first = backend.number();
        QTest::keyClick(window, Qt::Key_Space);
        QVERIFY(backend.canGoBack());
        QTest::keyClick(window, Qt::Key_Left);
        QCOMPARE(backend.number(), first);
        QTest::keyClick(window, Qt::Key_5);
        QCOMPARE(backend.style(), 4);
        QTest::keyClick(window, Qt::Key_Z, Qt::ControlModifier);
        QCOMPARE(backend.style(), 1);

        auto *waves = item(window->contentItem(), "style3");
        QVERIFY(waves);
        QTest::mouseClick(window, Qt::LeftButton, {}, waves->mapToScene(QPointF(waves->width() / 2, waves->height() / 2)).toPoint());
        QCOMPARE(backend.style(), 3);

        QTest::keyClick(window, Qt::Key_6);
        QCOMPARE(backend.style(), 5);
        QVERIFY(item(window->contentItem(), "style5"));
        auto *facts = item(window->contentItem(), "facts");
        QVERIFY(facts);
        QCOMPARE(facts->property("text").toString(), QString("Kyoto, in the evening"));

        QTest::keyClick(window, Qt::Key_S);
        auto *message = item(window->contentItem(), "message");
        QVERIFY(message);
        QTRY_VERIFY(message->property("text").toString().startsWith("Saved in "));

        // The caption reads on the accent: black on the fallback yellow.
        auto *button = item(window->contentItem(), "wallpaper");
        QVERIFY(button);
        QCOMPARE(button->property("contentItem").value<QQuickItem *>()->property("color").value<QColor>(),
                 theme.accentForeground());

        auto *help = window->findChild<QObject *>("help");
        QTest::keyClick(window, '?');
        QTRY_VERIFY(help->property("opened").toBool());
        // A Material popup animates out: `opened` drops at once, `visible` after.
        QTest::keyClick(window, Qt::Key_Escape);
        QTRY_VERIFY(!help->property("visible").toBool());

        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join('\n')));
        QCoreApplication::removeTranslator(&translator);
    }
};

QTEST_MAIN(MuralTests)
#include "mural_tests.moc"
