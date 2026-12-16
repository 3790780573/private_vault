require 'xcodeproj'

root = File.expand_path('..', __dir__)
project_path = File.join(root, 'ios', 'Runner.xcodeproj')
abort('找不到 ios/Runner.xcodeproj，请先运行 bootstrap_ios.ps1') unless File.exist?(project_path)
project = Xcodeproj::Project.open(project_path)

def group_for(project, name)
  project.main_group.groups.find { |group| group.path == name } ||
    project.main_group.new_group(name, name)
end

def add_sources(group, target, directory)
  Dir.glob(File.join(directory, '*.swift')).sort.each do |file|
    name = File.basename(file)
    reference = group.files.find { |item| item.path == name } || group.new_reference(name)
    unless target.source_build_phase.files_references.include?(reference)
      target.add_file_references([reference])
    end
  end
end

app = project.targets.find { |target| target.name == 'Runner' }
abort('找不到 Runner 编译目标') if app.nil?
add_sources(group_for(project, 'VaultNative'), app, File.join(root, 'ios', 'VaultNative'))

tests = project.targets.find { |target| target.name == 'RunnerTests' }
unless tests.nil?
  add_sources(group_for(project, 'RunnerTests'), tests, File.join(root, 'ios', 'RunnerTests'))
end

project.save
puts '已把 VaultNative 源文件和 RunnerTests 测试文件登记到 Xcode 工程。'
