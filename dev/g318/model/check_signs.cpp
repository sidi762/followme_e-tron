// Verify the exported display and both sides of each pylon, including the
// filename and UV island actually used by the OSG viewer. GPL-2.0-or-later.
#include <osg/Geode>
#include <osg/Geometry>
#include <osg/Texture2D>
#include <osgDB/ReadFile>
#include <osgDB/FileNameUtils>
#include <algorithm>
#include <iomanip>
#include <iostream>
#include <set>
#include <stdexcept>
#include <string>

struct Signs : osg::NodeVisitor {
    int display = 0, pylon = 0;
    osg::Vec3 firstNormal;
    int opposite = 0;
    explicit Signs() : NodeVisitor(TRAVERSE_ALL_CHILDREN) {}

    void apply(osg::Geode& node) override {
        const bool header = node.getName() == "bjmat-41";
        if (!header && node.getName() != "bjmat-57") return;
        auto state = node.getStateSet();
        auto tex = dynamic_cast<osg::Texture2D*>(
            state->getTextureAttribute(0, osg::StateAttribute::TEXTURE));
        const std::string name = header ? "pss-labels.dds" : "pss-pylon.dds";
        if (!tex || !tex->getImage() || osgDB::getSimpleFileName(tex->getImage()->getFileName()) != name)
            throw std::runtime_error("Wrong sign texture");
        for (unsigned n = 0; n < node.getNumDrawables(); ++n) {
            auto g = node.getDrawable(n)->asGeometry();
            auto uv = dynamic_cast<osg::Vec2Array*>(g->getTexCoordArray(0));
            auto xyz = dynamic_cast<osg::Vec3Array*>(g->getVertexArray());
            if (!uv || !xyz) throw std::runtime_error("Missing sign coordinates");
            for (unsigned i = 0; i < g->getNumPrimitiveSets(); ++i) {
                auto tris = g->getPrimitiveSet(i);
                for (unsigned j = 0; j < tris->getNumIndices(); j += 3) {
                    std::set<int> cells;
                    for (unsigned k = 0; k < 3; ++k) {
                        const auto& st = uv->at(tris->index(j + k));
                        int col = int(st.x() * 2);
                        int row = int(st.y() * 2048) / (header ? 144 : 96);
                        if (!header && col != 1)
                            throw std::runtime_error("Pylon misses name strip");
                        cells.insert(header ? row * 2 + col : row);
                    }
                    if (cells.size() != 1 || *cells.begin() != slot)
                        throw std::runtime_error("Sign samples another station");
                    if (!header) {
                        const auto a=tris->index(j), b=tris->index(j+1), c=tris->index(j+2);
                        const auto ab=uv->at(b)-uv->at(a), ac=uv->at(c)-uv->at(a);
                        // The first row of a DDS is V=0. Counterclockwise faces
                        // therefore have negative UV area when read normally.
                        if (ab.x()*ac.y()-ab.y()*ac.x() >= 0)
                            throw std::runtime_error("Mirrored or collapsed station lettering");
                        auto normal=(xyz->at(b)-xyz->at(a)) ^ (xyz->at(c)-xyz->at(a));
                        normal.normalize();
                        if (!pylon) firstNormal=normal;
                        if (normal*firstNormal < -.999f) ++opposite;
                    }
                    ++(header ? display : pylon);
                }
            }
        }
    }
    int slot = -1;
};

int main() try {
    std::string path;
    int slot;
    while (std::cin >> slot >> std::quoted(path)) {
        auto root = osgDB::readRefNodeFile(path);
        if (!root) throw std::runtime_error("OSGB not readable: " + path);
        Signs signs;
        signs.slot = slot;
        root->accept(signs);
        if (signs.display != 2 || signs.pylon != 4 || signs.opposite != 2)
            throw std::runtime_error("Expected a header and double-sided pylon: " + path);
    }
    return 0;
} catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    return 1;
}
