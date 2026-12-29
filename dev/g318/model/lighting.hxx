// Specialise only the offline G318 detail writer. No FlightGear plugin required.
// SPDX-License-Identifier: GPL-2.0-or-later
#include <osg/BlendFunc>
#include <osg/Depth>
#include <osg/Material>
#include <osg/PolygonOffset>
#include <osg/StateSet>

inline void stationLighting(unsigned id, osg::Material &m, osg::StateSet &state)
{
    const auto both = osg::Material::FRONT_AND_BACK;
    if (id == 35 || id == 40 || id == 58) {
        state.setAttributeAndModes(new osg::BlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA));
        state.setAttributeAndModes(new osg::Depth(osg::Depth::LEQUAL,0.0,1.0,false));
        state.setRenderingHint(osg::StateSet::TRANSPARENT_BIN);
        if (id == 40) {
            m.setAmbient(both,osg::Vec4(1.15f,1.10f,1.08f,1));
            m.setEmission(both,osg::Vec4(.20f,.21f,.22f,1));
            state.setAttributeAndModes(new osg::PolygonOffset(-1,-1));
        }
        return;
    }
    // Increase the contribution of diffuse skylight to the north facade
    // without making unlit aluminium emit light after dark.
    if (id == 32 || id == 34 || id == 36 || id == 37 || id == 38) {
        m.setAmbient(both,osg::Vec4(1.47f,1.43f,1.37f,1));
        m.setDiffuse(both,osg::Vec4(.78f,.78f,.79f,1));
        m.setSpecular(both,osg::Vec4(.085f,.085f,.09f,1));
        m.setShininess(both,29);
    }
    if (id == 33) m.setEmission(both,osg::Vec4(.60f,.62f,.64f,1));
    // Light reflected by the bay liners and steel deck only.
    if (id == 36 || id == 38) {
        m.setAmbient(both,osg::Vec4(.55f,.56f,.56f,1));
        m.setDiffuse(both,osg::Vec4(.20f,.21f,.22f,1));
        m.setEmission(both,osg::Vec4(.51f,.53f,.54f,1));
    }
    if (id == 37 || id == 42) {
        const bool warm = id == 42;
        m.setAmbient(both,warm ? osg::Vec4(1.71f,1.45f,1.20f,1) : osg::Vec4(1.74f,1.62f,1.43f,1));
        m.setDiffuse(both,warm ? osg::Vec4(.79f,.68f,.59f,1) : osg::Vec4(.70f,.70f,.72f,1));
        m.setSpecular(both,osg::Vec4(.24f,.25f,.26f,1));
        m.setShininess(both,42);
        m.setEmission(both,osg::Vec4(.104f,.115f,.13f,1));
    }
    if (id == 43) {
        m.setDiffuse(both,osg::Vec4(.21f,.24f,.28f,1));
        m.setAmbient(both,osg::Vec4(.34f,.37f,.4f,1));
        m.setSpecular(both,osg::Vec4(.38f,.4f,.41f,1));
        m.setShininess(both,65);
    }
    if (id == 41) {
        m.setDiffuse(both,osg::Vec4(.33f,.33f,.34f,1));
        m.setEmission(both,osg::Vec4(.75f,.78f,.79f,1));
    }
    if (id == 39) {
        m.setDiffuse(both,osg::Vec4(1.08f,1.10f,1.08f,1));
        m.setAmbient(both,osg::Vec4(.89f,.94f,.97f,1));
    }
    if (id == 44 || id == 45) {
        auto ink = id == 45 ? osg::Vec4(.13f,.53f,1.42f,1) : osg::Vec4(1.32f,1.46f,1.56f,1);
        m.setAmbient(both,ink);
        m.setDiffuse(both,ink);
        m.setEmission(both, id == 45 ? osg::Vec4(.02f,.06f,.27f,1) : osg::Vec4(.31f,.35f,.4f,1));
        state.setAttributeAndModes(new osg::PolygonOffset(-1,-1));
    }

    if (id == 46) { // rough slope above the concrete retaining wall
        m.setAmbient(both,osg::Vec4(1.47f,1.42f,1.4f,1));
        m.setDiffuse(both,osg::Vec4(.7f,.7f,.72f,1));
    }
    if (id == 47 || id==52) {
        const float k=id==47 ? 1.56f : 1.15f;
        m.setAmbient(both,osg::Vec4(k,k,k,1));
        m.setDiffuse(both,osg::Vec4(.53f,.53f,.55f,1));
        m.setSpecular(both,osg::Vec4(.06f,.06f,.07f,1));
        m.setShininess(both,37);
    }
    if (id == 48 || id == 49) {
        m.setAmbient(both,osg::Vec4(.22f,.24f,.26f,1));
        m.setDiffuse(both,osg::Vec4(.16f,.17f,.18f,1));
        m.setEmission(both,osg::Vec4(.238f,.25f,.28f,1));
    }
    if (id == 50) {
        m.setDiffuse(both,osg::Vec4(.08f,.08f,.08f,1));
        m.setAmbient(both,osg::Vec4(.22f,.24f,.25f,1));
        m.setEmission(both,osg::Vec4(.33f,.36f,.38f,1));
    }
    if (id == 51) {
        m.setAmbient(both,osg::Vec4(2.64f,.47f,.39f,1));
        m.setDiffuse(both,osg::Vec4(1.1f,.27f,.25f,1));
    }

    if (id == 53) {
        m.setAmbient(both,osg::Vec4(1.35f,1.32f,1.3f,1));
        m.setDiffuse(both,osg::Vec4(.52f,.52f,.52f,1));
        m.setEmission(both,osg::Vec4(.32f,.34f,.35f,1));
        state.setAttributeAndModes(new osg::BlendFunc(GL_SRC_ALPHA,GL_ONE_MINUS_SRC_ALPHA));
        state.setAttributeAndModes(new osg::Depth(osg::Depth::LEQUAL,0,1,false));
        state.setRenderingHint(osg::StateSet::TRANSPARENT_BIN);
        state.setAttributeAndModes(new osg::PolygonOffset(-1,-1));
    }
    if (id == 54) {
        m.setAmbient(both,osg::Vec4(.67f,.68f,.72f,1));
        m.setDiffuse(both,osg::Vec4(.36f,.39f,.44f,1));
        m.setSpecular(both,osg::Vec4(.45f,.45f,.45f,1));
        m.setShininess(both,41);
        m.setEmission(both,osg::Vec4(.44f,.47f,.48f,1));
    }
    if (id == 55) { // tinted acrylic, reverse-lit white wordmark
        m.setAmbient(both,osg::Vec4(.72f,.75f,.78f,1));
        m.setDiffuse(both,osg::Vec4(.37f,.38f,.40f,1));
        m.setEmission(both,osg::Vec4(.81f,.84f,.84f,1));
        m.setSpecular(both,osg::Vec4(.26f,.28f,.30f,1));
        m.setShininess(both,47);
    }
    if (id == 56 || id == 57) { // same diffuser behind station names and emblem
        m.setAmbient(both,osg::Vec4(.83f,.83f,.80f,1));
        m.setDiffuse(both,osg::Vec4(.38f,.38f,.40f,1));
        m.setEmission(both,osg::Vec4(.51f,.52f,.54f,1));
        m.setSpecular(both,osg::Vec4(.075f,.08f,.09f,1));
        m.setShininess(both,24);
    }

    // Graphite, warm grey and blue-grey factory cladding in the photo set.
    if (id >= 59 && id <= 61) {
        const float k = id == 59 ? .43f : (id == 60 ? .62f : .74f);
        m.setDiffuse(both,osg::Vec4(.77f*k,.76f*k,.75f*k,1));
        m.setAmbient(both,osg::Vec4(1.30f*k,1.19f*k,1.15f*k,1));
        m.setEmission(both,osg::Vec4(.10f*k,.10f*k,.11f*k,1));
        m.setSpecular(both,osg::Vec4(.13f,.13f,.14f,1));
        m.setShininess(both,38);
    }
}
