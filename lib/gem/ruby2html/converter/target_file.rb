# frozen_string_literal: true

module Ruby2html
  class Converter
    # The file converted code goes to. A file that is there already stays as it
    # is until the new one is complete, whatever happens: a full disk, Ctrl-C, a
    # kill.
    class TargetFile
      def initialize(path)
        @path = path
      end

      # What the file system knows the file by, whatever name it is given: on
      # macOS `É.rb` and `é.rb` are one. nil when it isn't there.
      def identity
        stat = File.lstat(@path)
        stat.ino.zero? ? File.realpath(@path) : [stat.dev, stat.ino]
      rescue Errno::ENOENT
        nil
      end

      # Why the file can't be written, or nil.
      def obstacle(force:)
        return unless present?
        return "#{@path} exists: --force overwrites it" unless force
        # Behind a link is a file nobody named, perhaps the template itself.
        return "#{@path} is not a regular file" unless File.lstat(@path).file?

        "#{@path} is read-only" unless File.writable?(@path)
      end

      def write(code, force:)
        force && present? ? replace(code) : create(code)
      end

      private
        def present?
          File.exist?(@path) || File.symlink?(@path)
        end

        # EXCL: another program may have written the file by now.
        def create(code)
          created = complete = false
          File.open(@path, File::WRONLY | File::CREAT | File::EXCL) do |file|
            created = true
            save(file, code)
          end
          complete = true
        ensure
          File.delete(@path) if created && !complete
        end

        def replace(code)
          require 'tempfile'
          old = File.stat(@path)
          Tempfile.create('.ruby2html', File.dirname(@path)) do |file|
            save(file, code)
            keep_owner(file, old)
            file.chmod(old.mode & 0o7777)
            file.close
            File.rename(file.path, @path)
          end
        end

        # On the disk, not only in its cache: the template may be deleted next.
        def save(file, code)
          file.write(code)
          file.fsync
        end

        def keep_owner(file, old)
          file.chown(old.uid, old.gid)
        rescue Errno::EPERM
          nil # only root can give a file away
        end
    end
  end
end
