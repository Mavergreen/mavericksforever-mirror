#!/bin/sh
# platform: host-agnostic -- sourced by bin/observe.sh and bin/mirror.sh on CI's Linux runner
#
# The downloads this mirror keeps, one per short name: each is a DMG that Mavericks Forever
# overwrites in place at https://mavericksforever.com/downloads/<DMG>, holding one installer
# package whose Distribution names the version, built from one upstream repo.
#
#   product_facts SHORT   sets P_NAME P_DMG P_PKG P_PKGID P_UPSTREAM P_BRANCH P_MIN P_SOURCE_HOLDS
#                         P_URL P_SOURCE_PREFIX; returns 1 for an unknown SHORT
#   product_license       prints the release notes' license paragraph for the product last set
#
# P_MIN is the smallest a real download can be (an error page is smaller); P_SOURCE_HOLDS is a
# path every source tarball of the upstream must hold (its license), or nothing is written.

PRODUCTS="aquatransport mip"

product_facts() {
    case ${1:-} in
    aquatransport)
        P_NAME="Aqua Transport" P_DMG=AquaTransport.dmg P_PKG=AquaTransport.pkg
        P_PKGID=Wowfunhappy.AquaTransport P_UPSTREAM=Wowfunhappy/AquaTransport P_BRANCH=main
        P_MIN=1048576 P_SOURCE_HOLDS=deps/owl/COPYING ;;
    mip)
        P_NAME=MIP P_DMG=MIP.dmg P_PKG=MIP.pkg
        P_PKGID=com.Wowfunhappy.MavMIP P_UPSTREAM=Wowfunhappy/MIP P_BRANCH=master
        P_MIN=65536 P_SOURCE_HOLDS=LICENSE ;;
    *) return 1 ;;
    esac
    P_SHORT=$1
    P_URL=https://mavericksforever.com/downloads/$P_DMG
    P_SOURCE_PREFIX=${P_DMG%.dmg}-source-
}

product_license() {
    case $P_SHORT in
    aquatransport) echo "The DMG bundles OWL (Open Wireless Link), which is GPLv3." ;;
    mip) echo "MIP is under the X11 license, in LICENSE in the source tarball." ;;
    esac
}
