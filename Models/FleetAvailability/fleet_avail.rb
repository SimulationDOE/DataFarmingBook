#!/usr/bin/env ruby
RubyVM::YJIT.enable if defined?(RubyVM::YJIT) && RubyVM::YJIT.respond_to?(:enable)

begin
  require 'simplekit'
  require 'quickstats'
  require 'random_variates'
  require 'optparse'
rescue LoadError => e
  missing = e.message.split[-1]
  STDERR.puts "\nERROR:  " + e.message
  STDERR.puts "\n\tRun the command \"gem install #{missing}\" to fix this."
  STDERR.puts "\t(This may require administrative privileges on Windows or"
  STDERR.puts "\tuse of the \"sudo\" command on OS X or linux.)"
  STDERR.puts
  exit
end


# Demonstration model of Fleet Availability

class FleetAvail
  include SimpleKit

  # model state
  attr_reader  :num_available_vehicles,
    :num_available_mechanics,
    :maintenance_queue_length,
    :breakdown_queue_length

  # model parameters
  attr_reader  :max_vehicles,
    :max_maintainers,
    :maintenance_cycle_in_days,
    :breakdown_mean,
    :maint_distribution,
    :maint_param1,
    :maint_param2,
    :prob_standard_maintenance,
    :repair_distribution,
    :repair_param1,
    :repair_param2,
    :prob_standard_repair,
    :repair_nonstd_multiplier,
    :halt_time,
    :output_type

  # the actual model implementation...

   def initialize(
      max_vehicles: max_vehicles,
      max_maintainers: max_maintainers,
      maintenance_cycle_in_days: maintenance_cycle_in_days,
      breakdown_mean: breakdown_mean,
      maint_distribution: maint_distribution,
      maint_param1: maint_param1,
      maint_param2: maint_param2,
      prob_standard_maintenance: prob_standard_maintenance,
      repair_distribution: repair_distribution,
      repair_param1: repair_param1,
      repair_param2: repair_param2,
      prob_standard_repair: prob_standard_repair,
      repair_nonstd_multiplier: repair_nonstd_multiplier,
      halt_time: halt_time,
      output_type: output_type,
      rngs: rngs,
      seed_provided: seed_provided,
      seed_value: seed_value
    )
    @max_vehicles = max_vehicles
    @max_maintainers = max_maintainers
    @maintenance_cycle_in_days = maintenance_cycle_in_days
    @breakdown_mean = breakdown_mean
    @maint_distribution = maint_distribution
    @maint_param1 = maint_param1
    @maint_param2 = maint_param2
    @prob_standard_maintenance = prob_standard_maintenance
    @repair_distribution = repair_distribution
    @repair_param1 = repair_param1
    @repair_param2 = repair_param2
    @prob_standard_repair = prob_standard_repair
    @repair_nonstd_multiplier = repair_nonstd_multiplier
    @halt_time = halt_time
    @output_type = output_type
    @rngs = rngs
    @seed_provided = seed_provided
    @seed_value = seed_value

    case @output_type
    when 's'
      STDOUT.printf "initial_stock,"
      STDOUT.printf "#maintainers,"
      STDOUT.printf "maintenance_cycle,"
      STDOUT.printf "breakdown_mean,"
      STDOUT.printf "maint_distribution,"
      case @maint_distribution
      when 'w'
        STDOUT.printf "maint_alpha,maint_beta,"
      when 'u'
        STDOUT.printf "maint_min,maint_max,"
      else
        STDERR.puts "\nInvalid option for maintenance distribution: #{@maint_distribution}"
        exit
      end
      STDOUT.printf "prob_std_maint,"
      STDOUT.printf "repair_distribution,"
      case @repair_distribution
      when 'w'
        STDOUT.printf "repair_alpha,repair_beta,"
      when 'u'
        STDOUT.printf "repair_min,repair_max,"
      else
        STDERR.puts "\nInvalid option for repair distribution: #{@repair_distribution}"
        exit
      end
      STDOUT.printf "prob_std_repair,"
      STDOUT.printf "repair_nonstd_multiplier,"
      STDOUT.printf "run_length,"
      STDOUT.printf "rnseed," if @seed_provided == true
      STDOUT.printf "average_availability,"
      STDOUT.printf "stddev_availability,"
      STDOUT.printf "min,"
      STDOUT.printf "10th_percentile,"
      STDOUT.printf "20th_percentile,"
      STDOUT.printf "median\n"
      STDOUT.printf("%d,%d,%d,%f,%s,%f,%f,%f,%s,%f,%f,%f,%f,%d,", max_vehicles, max_maintainers,
                    maintenance_cycle_in_days, breakdown_mean, maint_distribution, maint_param1, maint_param2,
                    prob_standard_maintenance,
                    repair_distribution, repair_param1, repair_param2, prob_standard_repair, repair_nonstd_multiplier,
                    halt_time / 8)
      STDOUT.printf("%d,", @seed_value) if @seed_provided == true

    when 'f'
      STDOUT.printf "initial_stock,"
      STDOUT.printf "#maintainers,"
      STDOUT.printf "maintenance_cycle,"
      STDOUT.printf "breakdown_mean,"
      STDOUT.printf "maint_distribution,"
      case @maint_distribution
      when 'w'
        STDOUT.printf "maint_alpha,maint_beta,"
      when 'u'
        STDOUT.printf "maint_min,maint_max,"
      else
        STDERR.puts "\nInvalid option for maintenance distribution: #{@maint_distribution}"
        exit
      end
      STDOUT.printf "prob_std_maint,"
      STDOUT.printf "repair_distribution,"
      case @repair_distribution
      when 'w'
        STDOUT.printf "repair_alpha,repair_beta,"
      when 'u'
        STDOUT.printf "repair_min,repair_max,"
      else
        STDERR.puts "\nInvalid option for repair distribution: #{@repair_distribution}"
        exit
      end
      STDOUT.printf "prob_std_repair,"
      STDOUT.printf "repair_nonstd_multiplier,"
      STDOUT.printf "run_length,"
      STDOUT.printf "rnseed," if @seed_provided == true
      STDOUT.print "day,availability\n"

    when 'd'
      STDOUT.print "day,availability\n"

    else
      STDERR.puts "\nInvalid output_type #{@output_type}"
      exit
    end

    @breakdown_distribution =
      # gamma: overall mean interbreakdown time = alpha * beta
      #     alpha is the shape, use alpha = 1 for exponential
      #     hardwired alpha = 10.0 so user just inputs mean
      RV::Gamma.new(alpha: 10.0, beta: @breakdown_mean / 10.0, rng: rngs[0])
      # RV::Exponential.new(rate: 1.0 / @breakdown_mean, rng: rngs[0])


    @stdRepairDistribution = case @repair_distribution
    when 'u'
      RV::Uniform.new(min: @repair_param1, max: @repair_param2, rng: rngs[1])
    when 'w'
      RV::Weibull.new(rate: 1.0 / @repair_param1, k: @repair_param2, rng: rngs[1])
    end

    @brokenRepairDistribution = case @repair_distribution
    when 'u'
      RV::Uniform.new(min: @repair_param1 * @repair_nonstd_multiplier, max: @repair_param2 * @repair_nonstd_multiplier, rng: rngs[2])
    when 'w'
      RV::Weibull.new(rate: 1.0 / (@repair_param1 * @repair_nonstd_multiplier), k: @repair_param2, rng: rngs[2])
    end

    @stdMaintenanceDistribution = case @maint_distribution
    when 'u'
      RV::Uniform.new(min: @maint_param1, max: @maint_param2, rng: rngs[3])
    when 'w'
      RV::Weibull.new(rate: 1.0 / @maint_param1, k: @maint_param2, rng: rngs[3])
    end

  end

  # init method kickstarts a simplekit model.  State variables are
  # set to initial values, and some preliminary events get scheduled
  def init
    @dailyStats = QuickStats.new
    @results = []
    @num_available_vehicles = @max_vehicles
    @num_available_mechanics = @max_maintainers
    @maintenance_queue_length = 0
    @breakdown_queue_length = 0
    @num_available_vehicles.times do |i|
      breakdown_time = @breakdown_distribution.next
      if (breakdown_time <= @maintenance_cycle_in_days)
        schedule(:breakdown, breakdown_time * 8)
      else
        schedule(:maintenance, @maintenance_cycle_in_days * 8)
      end
    end
    schedule(:shutDown, @halt_time)
    schedule(:dailyReport, 0.0)
  end

  # Event methods follow...

  def shutDown
    @results.sort!
    n = @results.length + 1

    case @output_type
    when 's'
      STDOUT.printf "%f,%f,%d,%d,%d,%d\n", @dailyStats.avg, @dailyStats.std_dev,
        @results[0], @results[0.1 * n], @results[0.2 * n], @results[0.5 * n]
    when 'd'
      STDOUT.printf "%d,%d\n", (model_time / 8.0).to_i, @num_available_vehicles
    when 'f'
      STDOUT.printf "%d,%d,%d,%f,%s,%f,%f,%f,%s,%f,%f,%f,%f,%d,", max_vehicles, max_maintainers,
        maintenance_cycle_in_days, breakdown_mean, maint_distribution, maint_param1, maint_param2,
        prob_standard_maintenance,
        repair_distribution, repair_param1, repair_param2, prob_standard_repair, repair_nonstd_multiplier,
        @halt_time / 8
      STDOUT.printf("%d,", @seed_value) if @seed_provided == true
      STDOUT.printf "%d,%d\n", (model_time / 8.0).to_i, @num_available_vehicles
    else
      STDERR.puts "\nInvalid output type: #{@output_type}"
      exit
    end
    halt
  end

  def dailyReport
    # model time is in operating hours given an 8 hour working day
    if model_time < @halt_time
      @results << @num_available_vehicles
      @dailyStats.new_obs(@num_available_vehicles)
      if @output_type == 'f'
        STDOUT.printf "%d,%d,%d,%f,%s,%f,%f,%f,%s,%f,%f,%f,%f,%d,", @max_vehicles, @max_maintainers,
          @maintenance_cycle_in_days, @breakdown_mean,
          @maint_distribution, @maint_param1, @maint_param2, @prob_standard_maintenance,
          @repair_distribution, @repair_param1, @repair_param2, @prob_standard_repair, @repair_nonstd_multiplier,
          @halt_time / 8
        STDOUT.printf("%d,", @seed_value) if @seed_provided == true
      end
      STDOUT.printf "%d,%d\n", (model_time / 8.0).to_i, @num_available_vehicles if output_type != 's'
    end
    schedule(:dailyReport, 8.0)
  end

  def breakdown
    @breakdown_queue_length += 1
    @num_available_vehicles -= 1
    schedule(:beginBreakdownService, 0.0) if (@num_available_mechanics > 0)
  end

  def maintenance
    @maintenance_queue_length += 1
    @num_available_vehicles -= 1
    schedule(:beginMaintenanceService, 0.0) if (@num_available_mechanics > 0)
  end

  def beginMaintenanceService
    @maintenance_queue_length -= 1
    @num_available_mechanics -= 1
    if (@rngs[4].rand <= @prob_standard_maintenance)
      schedule(:endService, @stdMaintenanceDistribution.next)
    else
      schedule(:endService, @brokenRepairDistribution.next)
    end
  end

  def beginBreakdownService
    @breakdown_queue_length -= 1
    @num_available_mechanics -= 1
    if (@rngs[5].rand <= @prob_standard_repair)
      schedule(:endService, @stdRepairDistribution.next)
    else
      schedule(:endService, @brokenRepairDistribution.next)
    end
  end

  def endService
    @num_available_mechanics += 1
    @num_available_vehicles += 1
    if (@maintenance_queue_length > 0)
      schedule(:beginMaintenanceService, 0.0)
    else
      schedule(:beginBreakdownService, 0.0) if (@breakdown_queue_length > 0)
    end
    breakdown_time = @breakdown_distribution.next
    if (breakdown_time <= @maintenance_cycle_in_days)
      schedule(:breakdown, breakdown_time * 8)
    else
      schedule(:maintenance, @maintenance_cycle_in_days * 8)
    end
  end
end


def err_msg
  STDERR.puts
  warn "\nMust supply fourteen command-line arguments:\n"
  warn "\tInitial stock level (int)"
  warn "\t#Maintenance personnel (int)"
  warn "\tMaintenance cycle length (int)"
  warn "\tMean days between breakdowns (double)"
  warn "\tMaintenance distribution choice [u|w]"
  warn "\tMaintenance distribution (in hours) parameters (double) (double):"
  warn "\t         min and max for uniform, alpha and beta for Weibull"
  warn "\tProportion receiving std maintenance (double)"
  warn "\tRepair distribution choice [u|w]"
  warn "\tRepair distribution (in hours) parameters (double) (double):"
  warn "\t         min and max for uniform, alpha and beta for Weibull"
  warn "\tProportion receiving std repair (double)"
  warn "\tNon-standard repair multiplier (double)"
  warn "\tNumber of days to run (int)"
  warn "\n\tOptions: for reproducibility use the -r option to provide an"
  warn "\t         integer rng seed (default uses system-generated seed)\n\n"
  warn "\tOptions: use the -t option to specify type of output as s, f, or d"
  warn "\t          (summary, full, or daily; default = summary)\n\n"
  warn "  Example 1: ruby #{File.basename($0)} 50 2 90 120 u 4 8 0.8 w 22.0 3.0 0.85 5.0 365  \n"
  warn "  Example 2: ruby #{File.basename($0)} -r 98765 -t f 50 2 90 120 u 4 8 0.8 w 22.0 3.0 0.85 5.0 365\n"
  STDERR.puts
end

seed_provided = false
seed_value = Random.new_seed & ((1 << 64) - 1)
options = {}
OptionParser.new do |opts|
  opts.banner = "Usage: #{$PROGRAM_NAME} [-h|--help] [filenames...[]"
  opts.on("-r", "--rnseed SEED") do |seed|
    seed_provided = true
    seed_value = seed
    # # generate 6 seeds from a single user-provided seed
    # rnseeds = Array(10000000..99999999).sample(6,random: Random.new(seed1.to_i))
    # options[:rngs] = rnseeds.map do |seed|
    #   Xoroshiro::Random.new(seed: seed.to_i) # Convert each element to integer to seed rng
    # end
    seed_setter = Random.new seed.to_i
    x_seeder = Xoroshiro::Random.new.set_state(Array.new(4) { seed_setter.rand(1<<63)})
    options[:rngs] = Array.new(6) { Xoroshiro::Random.new.set_state(x_seeder.jump.get_state) }
  end
  opts.on("-h", "--help", "-?") do
    options[:show_help] = true
    err_msg
    exit
  end
  opts.on("-t CHAR") do |char|
    options[:output_type] = char
  end
end.parse!
puts options[:show_help] if options[:show_help] == true

# Check for option defaults, correct number of inputs

if options[:output_type].nil?
  options[:output_type] = 's'
end
if options[:rngs].nil?
  # question: draw from integer range as above? do we need 6?
  options[:rngs] = Array.new(6) { Xoroshiro::Random.new }
else
  if options[:rngs].size != 6
    puts "Please provide one integer rng seed using the -r option,"
    puts "or leave out the -r option to use system-generated seed"
    exit
  end
end

if ARGV.length != 14
  err_msg
else
  # Run model based on command-line arguments...
  model_args = {
    max_vehicles: ARGV[0].to_i,
    max_maintainers: ARGV[1].to_i,
    maintenance_cycle_in_days: ARGV[2].to_i,
    breakdown_mean: ARGV[3].to_f,
    maint_distribution: ARGV[4].to_s,
    maint_param1: ARGV[5].to_f,
    maint_param2: ARGV[6].to_f,
    prob_standard_maintenance: ARGV[7].to_f,
    repair_distribution: ARGV[8].to_s,
    repair_param1: ARGV[9].to_f,
    repair_param2: ARGV[10].to_f,
    prob_standard_repair: ARGV[11].to_f,
    repair_nonstd_multiplier: ARGV[12].to_f,
    halt_time: 8.0 * ARGV[13].to_i,
    output_type: options[:output_type],
    rngs: options[:rngs],
    seed_provided: seed_provided,
    seed_value: seed_value
  }

  FleetAvail.new( **model_args ).run
end
