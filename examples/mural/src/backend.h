#pragma once

#include <QHash>
#include <QImage>
#include <QObject>
#include <QProcess>
#include <QQuickImageProvider>
#include <QSize>
#include <QStringList>
#include <QThreadPool>

#include "painter.h"
#include "places.h"

class Theme;

// One picture at a time: its style and its number, the ones before it, and
// what can be done with it. Painting happens on a thread of its own.
class Backend : public QObject {
    Q_OBJECT
    Q_PROPERTY(int style READ style WRITE setStyle NOTIFY pictureChanged)
    Q_PROPERTY(int number READ number NOTIFY pictureChanged)
    Q_PROPERTY(bool canGoBack READ canGoBack NOTIFY pictureChanged)
    Q_PROPERTY(bool hasPlaces READ hasPlaces CONSTANT)
    Q_PROPERTY(QString place READ place NOTIFY pictureChanged)
    Q_PROPERTY(QSize wallpaperSize READ wallpaperSize CONSTANT)
    Q_PROPERTY(QString source READ source NOTIFY painted)
    Q_PROPERTY(double milliseconds READ milliseconds NOTIFY painted)
    Q_PROPERTY(bool saving READ saving NOTIFY savingChanged)
    Q_PROPERTY(QString message READ message NOTIFY messageChanged)

public:
    // Where things go. Tests pass temp directories and a fake command.
    struct Places {
        QString pictures;
        QString backgrounds;
        QString themeName;
        QString setBackground;
        // The user's own pictures of places; without any, that style isn't offered.
        QString placeFolder = {};
    };
    static Places places();

    explicit Backend(Theme *theme, const Places &places = Backend::places(), QSize wallpaper = {},
                     QObject *parent = nullptr);
    ~Backend() override;

    int style() const { return m_pictures[m_at].style; }
    int number() const { return m_pictures[m_at].number; }
    bool canGoBack() const { return m_at > 0; }
    bool hasPlaces() const { return !m_placeList.isEmpty(); }
    // The place shown and its time of day, or nothing for a style of Zeus.
    QString place() const;
    QSize wallpaperSize() const { return m_wallpaper; }
    QString source() const { return m_source; }
    double milliseconds() const { return m_milliseconds; }
    bool saving() const { return m_saving; }
    QString message() const;
    QImage image() const { return m_image; }

    void setStyle(int style);
    // The size the window shows the picture at, in pixels of the screen.
    Q_INVOKABLE void showAt(int width, int height);
    Q_INVOKABLE void another();
    Q_INVOKABLE void back();
    // The picture after this one, or a new one after the last.
    Q_INVOKABLE void forward();
    Q_INVOKABLE void save();
    Q_INVOKABLE void setAsWallpaper();
    // The message and the place are rebuilt, since they are translated here.
    void retranslate() {
        emit messageChanged();
        emit pictureChanged();
    }

signals:
    void pictureChanged();
    void painted();
    void savingChanged();
    void messageChanged();

private:
    enum class Said { Nothing, Saved, Wallpaper, NoOmarchy, Failed };
    struct Picture {
        int style;
        int number;
    };

    bool inPlaces() const;
    QString themeName() const;
    Order order(QSize size) const;
    void add(Picture picture);
    void paint();
    void write(const QString &folder, bool wallpaper);
    void say(Said said, const QString &detail = {});

    Theme *m_theme;
    Places m_places;
    QList<Place> m_placeList;
    QSize m_wallpaper;
    QList<Picture> m_pictures;
    int m_at = 0;
    QSize m_shown;
    Order m_painting;
    bool m_busy = false;
    QImage m_image;
    QString m_source;
    int m_count = 0;
    double m_milliseconds = 0;
    bool m_saving = false;
    Said m_said = Said::Nothing;
    QString m_detail;
    QProcess m_setting;
    // One thread: there is one graphics card.
    QThreadPool m_pool;
};

// Gives the picture of the backend to an Image of QML.
class PictureProvider : public QQuickImageProvider {
public:
    explicit PictureProvider(const Backend *backend)
        : QQuickImageProvider(QQuickImageProvider::Image), m_backend(backend) {}
    QImage requestImage(const QString &, QSize *size, const QSize &) override {
        if (size)
            *size = m_backend->image().size();
        return m_backend->image();
    }

private:
    const Backend *m_backend;
};
