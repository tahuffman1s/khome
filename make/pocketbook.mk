POCKETBOOK_DIR = $(PLATFORM_DIR)/pocketbook
# khome: a release is the whole of khome, named after the khome version
#        (khome-<build>-v<version>.zip), not after the KOReader engine inside it.
PB_PACKAGE = khome-$(DIST)$(KODEDUG_SUFFIX)-v$(KHOME_VERSION).zip
KHOME_PB_DIR = $(POCKETBOOK_DIR)/khome

define UPDATE_PATH_EXCLUDES +=
tools
endef

update-prepare: all
	# ensure that the binaries were built for ARM
	file --dereference $(INSTALL_DIR)/koreader/luajit | grep ARM
	# Pocketbook launching scripts
	rm -rf $(INSTALL_DIR)/{applications,system}
	mkdir -p $(INSTALL_DIR)/applications
	mkdir -p $(INSTALL_DIR)/system/bin
	# khome: the one entry in the PocketBook's apps is khome's launcher, and "Open
	#        with" goes through it (system/bin/khome.app). The engine goes in khome's
	#        own folder, applications/khome: nothing in a release is named like
	#        KOReader's files, so both can be on one device. The forwarder for "start
	#        with the PocketBook" is shipped inside the engine folder under another
	#        name, never in system/bin and never as an ".app" (the apps list would show
	#        it): only the owner turns that on (Settings); unpacking a release must not.
	$(SYMLINK) $(KHOME_PB_DIR)/khome.app $(INSTALL_DIR)/applications/
	$(SYMLINK) $(KHOME_PB_DIR)/system_khome.app $(INSTALL_DIR)/system/bin/khome.app
	rm -rf $(INSTALL_DIR)/koreader/khome
	install -d $(INSTALL_DIR)/koreader/khome
	$(SYMLINK) $(KHOME_PB_DIR)/bookshelf.app $(INSTALL_DIR)/koreader/khome/boot-forwarder.sh
	sed -e 's|^RELEASE_REPO=.*|RELEASE_REPO=$(KHOME_RELEASE_REPO)|' $(KHOME_PB_DIR)/release.cfg > $(INSTALL_DIR)/koreader/khome/release.cfg
	$(SYMLINK) $(INSTALL_DIR)/koreader $(INSTALL_DIR)/applications/khome

update-zip: update-prepare
	$(strip $(call mkupdate,--manifest-transform=/^system\//d $(PB_PACKAGE),applications/khome)) applications system

update: update-zip
