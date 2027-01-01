#include "cli.h"

#include <QColor>
#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSaveFile>
#include <QTextStream>

#include "painter.h"
#include "places.h"
#include "theme.h"

namespace {

const char *usage = "mural - wallpapers in the colors of the Omarchy theme\n"
                    "\n"
                    "  mural                          open the window\n"
                    "  mural render OUT.png           paint a picture without a window\n"
                    "\n"
                    "Options of render:\n"
                    "  --style NAME     silk, ridges, contours, waves or bloom (ridges)\n"
                    "  --number N       which picture, from 1 to 9999 (1)\n"
                    "  --place NAME     a picture of ~/.local/share/mural/places instead of a style\n"
                    "  --size WxH       its size (3840x2160)\n"
                    "  --theme NAME     an Omarchy theme, or a colors.toml (the current theme)\n"
                    "  --json           say what was painted as JSON\n";

int refuse(const QString &why) {
    QTextStream(stderr) << "mural: " << why << '\n';
    return 1;
}

// The palette of a theme given by its name, or by its file.
QString paletteFile(const QString &theme) {
    const QString home = QDir::homePath();
    if (theme.isEmpty())
        return home + "/.local/state/omarchy/current/theme/colors.toml";
    if (theme.contains('/') || theme.endsWith(".toml"))
        return theme;
    const QString own = home + "/.config/omarchy/themes/" + theme + "/colors.toml";
    return QFileInfo::exists(own) ? own : "/usr/share/omarchy/themes/" + theme + "/colors.toml";
}

} // namespace

bool Cli::wanted(int argc, char *argv[]) {
    if (argc < 2)
        return false;
    const QByteArray first(argv[1]);
    return first == "render" || first == "--help" || first == "-h" || first == "--version";
}

int Cli::run(int argc, char *argv[]) {
    QCoreApplication app(argc, argv);
    QStringList arguments = app.arguments().mid(1);
    const QString command = arguments.takeFirst();
    if (command == "--version") {
        QTextStream(stdout) << "mural 0.1.0\n";
        return 0;
    }
    if (command != "render" || arguments.contains("--help")) {
        QTextStream(stdout) << usage;
        return 0;
    }

    QString out, style = "ridges", number = "1", size = "3840x2160", theme, place;
    bool json = false;
    while (!arguments.isEmpty()) {
        const QString argument = arguments.takeFirst();
        QString *value = argument == "--style" ? &style : argument == "--number" ? &number : argument == "--size" ? &size
                       : argument == "--theme" ? &theme : argument == "--place" ? &place : nullptr;
        if (value) {
            if (arguments.isEmpty())
                return refuse(argument + " needs a value");
            *value = arguments.takeFirst();
        } else if (argument == "--json") {
            json = true;
        } else if (argument.startsWith('-') || !out.isEmpty()) {
            return refuse("what is " + argument + "? See mural --help");
        } else {
            out = argument;
        }
    }

    Order order;
    order.style = Painter::styles().indexOf(style);
    if (order.style < 0)
        return refuse("there is no style " + style + ": " + Painter::styles().join(", "));
    bool good = false;
    order.number = number.toInt(&good);
    if (!good || order.number < 1 || order.number > 9999)
        return refuse("--number goes from 1 to 9999");
    static const QRegularExpression both("^([1-9][0-9]{1,4})x([1-9][0-9]{1,4})$");
    const auto match = both.match(size);
    order.size = QSize(match.captured(1).toInt(), match.captured(2).toInt());
    if (!match.hasMatch() || order.size.width() > 16384 || order.size.height() > 16384)
        return refuse("--size is a width and a height, as in 3840x2160, up to 16384");
    if (!place.isEmpty()) {
        QStringList names;
        for (const Place &one : PlaceFolder::read(PlaceFolder::standard())) {
            names << one.id;
            if (one.id == place)
                order.file = one.file;
        }
        if (order.file.isEmpty())
            return refuse("there is no place " + place + " in " + PlaceFolder::standard()
                          + (names.isEmpty() ? QString() : ": " + names.join(", ")));
    }
    const Theme::Palette palette = Theme::readThemeColors(paletteFile(theme));
    if (palette.colors.isEmpty() && !theme.isEmpty())
        return refuse("there are no colors in " + paletteFile(theme));
    order.theme = Painter::inks(palette.colors);
    if (out.isEmpty())
        return refuse("which file? As in mural render wall.png");

    const Painted done = Painter::paint(order);
    if (!done.error.isEmpty())
        return refuse(done.error);
    QSaveFile file(out);
    file.setDirectWriteFallback(false);
    if (!file.open(QIODevice::WriteOnly) || !done.image.save(&file, "PNG") || !file.commit())
        return refuse("cannot write " + out + ": " + file.errorString());
    if (json) {
        QJsonObject said{{"file", QFileInfo(out).absoluteFilePath()}, {"width", order.size.width()}, {"height", order.size.height()},
                         {"milliseconds", done.milliseconds}};
        if (place.isEmpty()) {
            said["style"] = style;
            said["number"] = order.number;
        } else {
            said["place"] = place;
        }
        QTextStream(stdout) << QJsonDocument(said).toJson(QJsonDocument::Compact) << '\n';
    }
    return 0;
}
