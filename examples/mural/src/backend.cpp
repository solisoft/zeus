#include "backend.h"

#include <QDir>
#include <QEventLoopLocker>
#include <QFile>
#include <QGuiApplication>
#include <QRandomGenerator>
#include <QSaveFile>
#include <QScreen>
#include <QStandardPaths>
#include <memory>

#include "theme.h"

namespace {

// The largest screen, since Omarchy puts one picture on all of them.
QSize screenSize() {
    QSize largest(1920, 1080);
    qint64 most = 0;
    for (const QScreen *screen : QGuiApplication::screens()) {
        const QSize size = (QSizeF(screen->size()) * screen->devicePixelRatio()).toSize();
        if (const qint64 pixels = qint64(size.width()) * size.height(); pixels > most) {
            most = pixels;
            largest = size;
        }
    }
    return largest;
}

QHash<QString, QColor> colorsOf(const Theme *theme) {
    QHash<QString, QColor> colors;
    const QVariantMap all = theme->colors();
    for (auto it = all.begin(); it != all.end(); ++it)
        colors.insert(it.key(), it.value().value<QColor>());
    return colors;
}

int anyNumber() {
    return QRandomGenerator::global()->bounded(1, 10000);
}

} // namespace

Backend::Places Backend::places() {
    return {QStandardPaths::writableLocation(QStandardPaths::PicturesLocation),
            QDir::homePath() + "/.config/omarchy/backgrounds",
            QDir::homePath() + "/.local/state/omarchy/current/theme.name",
            QStandardPaths::findExecutable("omarchy-theme-bg-set"), PlaceFolder::standard()};
}

Backend::Backend(Theme *theme, const Places &places, QSize wallpaper, QObject *parent)
    : QObject(parent), m_theme(theme), m_places(places), m_placeList(PlaceFolder::read(places.placeFolder)),
      m_wallpaper(wallpaper.isEmpty() ? screenSize() : wallpaper), m_pictures{{1, anyNumber()}} {
    m_pool.setMaxThreadCount(1);
    connect(theme, &Theme::changed, this, &Backend::paint);
    connect(&m_setting, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            say(Said::Failed, m_setting.errorString());
    });
    connect(&m_setting, &QProcess::finished, this, [this](int code, QProcess::ExitStatus status) {
        if (code == 0 && status == QProcess::NormalExit)
            say(Said::Wallpaper);
        else
            say(Said::Failed, QString::fromUtf8(m_setting.readAllStandardError()).trimmed());
    });
}

Backend::~Backend() {
    m_pool.waitForDone();
    m_setting.disconnect();
    // The command only asks the shell for the change, which takes a moment.
    if (m_setting.state() != QProcess::NotRunning)
        m_setting.waitForFinished(3000);
}

QString Backend::message() const {
    switch (m_said) {
    case Said::Saved:
        return tr("Saved in %1").arg(m_detail);
    case Said::Wallpaper:
        return tr("This is your wallpaper now");
    case Said::NoOmarchy:
        return tr("Omarchy isn't here to set it. Saved in %1").arg(m_detail);
    case Said::Failed:
        return tr("That didn't work: %1").arg(m_detail);
    case Said::Nothing:
        break;
    }
    return {};
}

bool Backend::inPlaces() const {
    return style() == Painter::styles().size();
}

QString Backend::place() const {
    if (!inPlaces())
        return {};
    const Place &place = m_placeList[number() - 1];
    if (place.time == "dawn")
        return tr("%1, at dawn").arg(place.name);
    if (place.time == "day")
        return tr("%1, by day").arg(place.name);
    if (place.time == "evening")
        return tr("%1, in the evening").arg(place.name);
    if (place.time == "night")
        return tr("%1, at night").arg(place.name);
    return place.name;
}

QString Backend::themeName() const {
    if (m_places.themeName.isEmpty())
        return {};
    QFile file(m_places.themeName);
    return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()).trimmed() : QString();
}

Order Backend::order(QSize size) const {
    // A place keeps its own colors, so a change of theme leaves it alone.
    if (inPlaces())
        return {style(), number(), size, {}, m_placeList[number() - 1].file};
    return {style(), number(), size, Painter::inks(colorsOf(m_theme)), {}};
}

void Backend::say(Said said, const QString &detail) {
    m_said = said;
    m_detail = detail;
    emit messageChanged();
}

void Backend::add(Picture picture) {
    // What was after this picture is forgotten, as in any undo.
    m_pictures.resize(m_at + 1);
    m_pictures << picture;
    ++m_at;
    say(Said::Nothing);
    emit pictureChanged();
    paint();
}

void Backend::setStyle(int style) {
    if (style == this->style() || style < 0)
        return;
    if (style < Painter::styles().size())
        add({style, number()});
    else if (style == Painter::styles().size() && hasPlaces())
        add({style, PlaceFolder::first(m_placeList, themeName(), m_theme->light()) + 1});
}

void Backend::another() {
    // There are few places: the next one, rather than any.
    add({style(), inPlaces() ? number() % int(m_placeList.size()) + 1 : anyNumber()});
}

void Backend::back() {
    if (m_at == 0)
        return;
    --m_at;
    say(Said::Nothing);
    emit pictureChanged();
    paint();
}

void Backend::forward() {
    if (m_at + 1 == m_pictures.size())
        return another();
    ++m_at;
    say(Said::Nothing);
    emit pictureChanged();
    paint();
}

void Backend::showAt(int width, int height) {
    const QSize size(width, height);
    if (size.isEmpty() || size == m_shown)
        return;
    m_shown = size;
    paint();
}

void Backend::paint() {
    // One at a time: what is asked meanwhile is painted once this one is there.
    if (m_busy || m_shown.isEmpty())
        return;
    const Order order = this->order(m_shown);
    if (order == m_painting)
        return;
    m_painting = order;
    m_busy = true;
    m_pool.start([this, order] {
        const Painted done = Painter::paint(order);
        QMetaObject::invokeMethod(this, [this, done] {
            m_busy = false;
            if (!done.error.isEmpty()) {
                say(Said::Failed, done.error);
            } else {
                m_image = done.image;
                m_milliseconds = done.milliseconds;
                m_source = QStringLiteral("image://mural/%1").arg(++m_count);
                emit painted();
            }
            paint();
        });
    });
}

void Backend::save() {
    write(m_places.pictures, false);
}

void Backend::setAsWallpaper() {
    // Omarchy looks for the pictures of a theme in a folder with its name, and
    // offers them when the user picks a background.
    const QString theme = themeName();
    if (theme.isEmpty() || theme.contains('/') || m_places.setBackground.isEmpty())
        write(m_places.pictures, true);
    else
        write(m_places.backgrounds + '/' + theme, true);
}

void Backend::write(const QString &folder, bool wallpaper) {
    if (m_saving)
        return;
    m_saving = true;
    emit savingChanged();
    const Order order = this->order(m_wallpaper);
    const QString name = inPlaces() ? m_placeList[number() - 1].id
                                    : Painter::styles()[order.style] + '-' + QString::number(order.number);
    const QString path = QStringLiteral("%1/mural-%2.png").arg(folder, name);
    const bool omarchy = folder != m_places.pictures;
    // The picture is finished even when the window closes before it.
    auto locker = std::make_shared<QEventLoopLocker>();
    m_pool.start([this, order, path, wallpaper, omarchy, locker] {
        const Painted done = Painter::paint(order);
        QString error = done.error;
        if (error.isEmpty()) {
            QDir().mkpath(QFileInfo(path).path());
            QSaveFile file(path);
            file.setDirectWriteFallback(false);
            if (!file.open(QIODevice::WriteOnly) || !done.image.save(&file, "PNG") || !file.commit())
                error = file.errorString();
        }
        QMetaObject::invokeMethod(this, [this, path, error, wallpaper, omarchy, locker] {
            m_saving = false;
            emit savingChanged();
            QString shown = path;
            if (shown.startsWith(QDir::homePath() + '/'))
                shown.replace(0, QDir::homePath().size(), "~");
            if (!error.isEmpty())
                say(Said::Failed, error);
            else if (!wallpaper)
                say(Said::Saved, shown);
            else if (!omarchy)
                say(Said::NoOmarchy, shown);
            else
                m_setting.start(m_places.setBackground, {path});
        });
    });
}
